// LoopFollow
// WatchPager.swift

import SwiftUI
import UserNotifications
import WatchKit

/// Fork: Pager on the watch: its settings from the iPhone, when each button last paged, the page
/// waiting to be paged back, and sending pages through LF Hub.
@MainActor
final class WatchPager: ObservableObject {
    static let shared = WatchPager()

    /// The Pager page's tab: left of the main graph (0).
    static let tab = -1

    @Published private(set) var settings: PagerSettings
    /// The last page that came in, until this watch pages its sender back.
    @Published private(set) var reply: PagePayload?
    /// When each button, by its target, last paged.
    @Published private(set) var lastPages: [String: Date]
    /// A page's alert was opened: the app shows Pager, on the button that pages the sender back.
    @Published var openPending = false
    /// The last page with a voice message, to play it again.
    @Published private(set) var lastVoice: PagePayload?

    private static let lastPagesKey = "pagerLastPages"

    private init() {
        settings = PagerAppGroup.settings
        reply = PagerAppGroup.reply
        lastVoice = PagerAppGroup.lastVoice
        lastPages = UserDefaults.standard.dictionary(forKey: Self.lastPagesKey) as? [String: Date] ?? [:]
    }

    /// The iPhone's Pager settings; nil, from an iPhone that has none, keeps the ones the watch has.
    func receive(settings new: PagerSettings?) {
        guard let new, new != settings else { return }
        settings = new
        PagerAppGroup.settings = new
    }

    /// Reads the page waiting again: the notification extension keeps the ones that come in.
    func refresh() {
        reply = PagerAppGroup.reply
        if let voice = PagerAppGroup.lastVoice, !PagerVoiceFiles.playable(voice) { expireVoice(voice) }
        lastVoice = PagerAppGroup.lastVoice
        PagerVoiceFiles.removeOld()
    }

    func received(_ page: PagePayload) {
        PagerAppGroup.received(page)
        reply = PagerAppGroup.reply
        lastVoice = PagerAppGroup.lastVoice
        // A voice message that comes in while Pager is on screen plays at once.
        if page.voice != nil, WKApplication.shared().applicationState == .active { playVoice(page) }
    }

    /// Plays the page's voice message, once, within five minutes of the page, fetching it first if
    /// the notification extension could not. Played or too old, it is gone.
    func playVoice(_ page: PagePayload) {
        guard page.voice != nil else { return }
        guard PagerVoiceFiles.playable(page) else {
            expireVoice(page)
            return
        }
        if PagerVoiceRecorder.shared.play(pageID: page.id) {
            expireVoice(page)
            return
        }
        guard let voice = page.voice, let hubURL = WatchHubAppGroup.hubURL else { return }
        Task {
            guard await PagerVoiceFiles.fetch(voice, pageID: page.id, hubURL: hubURL) != nil,
                  PagerVoiceFiles.playable(page), PagerVoiceRecorder.shared.play(pageID: page.id)
            else { return }
            expireVoice(page)
        }
    }

    /// The voice message is done with: played, or older than five minutes.
    private func expireVoice(_ page: PagePayload) {
        PagerAppGroup.markPlayed(page.id)
        PagerVoiceFiles.remove(pageID: page.id)
        lastVoice = PagerAppGroup.lastVoice
    }

    /// Tap, tap, then a long buzz, while the app is open. The watch has no long haptic, so a quick
    /// run of strong taps makes the buzz; with the app closed, a page gets the system's own tap.
    static func playPageHaptic() {
        let device = WKInterfaceDevice.current()
        let rhythm: [(TimeInterval, WKHapticType)] = [
            (0, .click), (0.3, .click),
            (0.75, .notification), (0.95, .notification), (1.15, .notification), (1.35, .notification),
        ]
        for (at, haptic) in rhythm {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { device.play(haptic) }
        }
    }

    /// A page's alert was opened: Pager shows, and plays its voice message.
    func opened(_ page: PagePayload) {
        received(page)
        openPending = true
        playVoice(page)
    }

    /// The button Pager starts on: the one that pages back the person who paged, else the first.
    var startIndex: Int {
        guard let reply else { return 0 }
        return settings.buttons.firstIndex { !$0.pagesEveryone && $0.target == reply.from } ?? 0
    }

    /// Pages the button's person, or everyone, with a voice message when there is one. A page that
    /// reaches the person waiting to be paged back answers their page.
    func page(_ button: PagerButton, voice: (clip: Data, ms: Int)? = nil) async -> WatchHub.PageResult {
        let result = await WatchHub.shared.page(to: button.target, voice: voice)
        guard case .sent = result else { return result }
        lastPages[button.target] = Date()
        UserDefaults.standard.set(lastPages, forKey: Self.lastPagesKey)
        if let reply, button.pages(reply.from) {
            PagerFollowUps.stop(pageID: reply.id)
            PagerAppGroup.reply = nil
            self.reply = nil
        }
        return result
    }
}

/// Fork: the notification category of a page on the watch, with Open Pager.
enum WatchPagerAlerts {
    static let openAction = "lfhub.page.open"

    static var category: UNNotificationCategory {
        let open = UNNotificationAction(identifier: openAction, title: "Open Pager", options: [.foreground])
        // Dismissing the page reaches the app too, which stops the alerts that follow it.
        return UNNotificationCategory(identifier: PagePayload.category, actions: [open], intentIdentifiers: [],
                                      options: [.customDismissAction])
    }

    /// The page an answer to its alert opens: a tap on it or Open Pager. Nil for anything else.
    static func opened(_ response: UNNotificationResponse) -> PagePayload? {
        guard response.actionIdentifier == openAction
            || response.actionIdentifier == UNNotificationDefaultActionIdentifier
        else { return nil }
        return PagePayload(userInfo: response.notification.request.content.userInfo)
    }
}
