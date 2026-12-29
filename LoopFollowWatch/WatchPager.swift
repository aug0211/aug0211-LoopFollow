// LoopFollow
// WatchPager.swift

import AppIntents
import AVFoundation
import SwiftUI
import UserNotifications
import WatchKit
import WidgetKit

/// Fork: Pager on the watch: its settings from the iPhone, when each button last paged, the page
/// waiting to be paged back, this person's pages and replies of the last day, and sending pages,
/// replies and Done through LF Hub.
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
    /// The alert opened last, whose chat Pager opens: Everyone's, or the sender's (PagerView).
    @Published var openChat: PagePayload?
    /// The last page with a voice message, until it plays.
    @Published private(set) var lastVoice: PagePayload?
    /// The person whose button Pager shows next: the sender of a voice message as it plays, so
    /// holding the button answers them. Pager clears it once it has moved there.
    @Published var focus: String?
    /// The button Pager shows next, by whom it pages: the one a person's complication was tapped
    /// for. Pager clears it once it has moved there.
    @Published var pick: String?
    /// Voice messages being fetched from the hub, by page, so each is fetched once.
    private var fetching: Set<String> = []
    /// This person's pages and replies of the last day, as LF Hub last listed them.
    @Published private(set) var conversation: PagerConversation?
    private var loading = false
    private var loadAgain = false

    private static let lastPagesKey = "pagerLastPages"

    private init() {
        settings = PagerAppGroup.settings
        reply = PagerAppGroup.reply
        lastVoice = PagerAppGroup.lastVoice
        lastPages = UserDefaults.standard.dictionary(forKey: Self.lastPagesKey) as? [String: Date] ?? [:]
    }

    /// The iPhone's Pager settings; nil, from an iPhone that has none, keeps the ones the watch has.
    /// New Quick Replies go on page alerts at once.
    func receive(settings new: PagerSettings?) {
        guard let new, new != settings else { return }
        let repliesChanged = new.replies != settings.replies
        let buttonsChanged = new.buttons != settings.buttons
        settings = new
        PagerAppGroup.settings = new
        if repliesChanged { PagerReplies.register(WatchPagerAlerts.categories) }
        // Siri and the Action button learn the people as they change.
        if buttonsChanged { WatchPagerShortcuts.updateAppShortcutParameters() }
        // The watch face's complications for each person follow the buttons too.
        if buttonsChanged {
            WidgetCenter.shared.invalidateConfigurationRecommendations()
            WidgetCenter.shared.reloadTimelines(ofKind: "PagerPerson")
        }
    }

    /// Reads this person's pages and replies of the last day from LF Hub again; a read asked for while
    /// one runs follows it.
    /// Follows Pager while a chat is open on a raised wrist: LF Hub holds each request until Pager
    /// changes and answers with the conversation, so a status shows in one request, and none go
    /// while nothing changes but one each 25 seconds. Ends when the task is canceled, as the chat
    /// closes or the wrist goes down.
    func follow() async {
        var known: Int64?
        while !Task.isCancelled {
            switch await WatchHub.shared.messages(since: known, wait: 25) {
            case let .changed(fresh, change):
                conversation = fresh
                // A hub that can't hold the request answers at once: then ask again in a while.
                if change == nil || change == known { try? await Task.sleep(nanoseconds: 10_000_000_000) }
                known = change
            case .same:
                continue
            case nil:
                if Task.isCancelled { return }
                // LF Hub can't be reached: try again shortly, from what it has then.
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                known = nil
            }
        }
    }

    func loadConversation() {
        guard !loading else {
            loadAgain = true
            return
        }
        loading = true
        Task {
            repeat {
                loadAgain = false
                if let fresh = await WatchHub.shared.messages() { conversation = fresh }
            } while loadAgain
            loading = false
        }
    }

    /// The pages from `button`'s person, or from anyone with everyone, still to be marked done here.
    func open(for button: PagerButton) -> [PagerMessage] {
        conversation?.open(for: button) ?? []
    }

    /// Pages and replies LF Hub was told this person read, so each is told once.
    private var readSent: Set<String> = []

    /// Tells LF Hub this person read these pages and replies, each once; those it could not take go
    /// again next time.
    /// Fork: `via` says how, for LF Hub's log: "chat", "opened", or "alert", the alert shown in full.
    func markRead(_ ids: [String], via: String) {
        let new = Array(Set(ids.map { PagerID.normalized($0) }).subtracting(readSent))
        guard !new.isEmpty else { return }
        readSent.formUnion(new)
        PagerReplies.removeAlerts(for: new) // Fork: read here, so their alerts go, as in Messages
        Task {
            let taken = await WatchHub.shared.read(ids: new, via: via)
            if !taken { readSent.subtract(new) }
        }
    }

    /// The pages and replies of others that `button`'s conversation shows and this person has not
    /// read: LF Hub is told they read them, so their senders see it, and everyone in the chat sees how
    /// far they have read.
    func markShownRead(for button: PagerButton, in conversation: PagerConversation?) {
        // Fork: only on a raised wrist, with Pager in front: a chat left open is not being read.
        guard let conversation, WKApplication.shared().applicationState == .active else { return }
        let shown = conversation.open(for: button) + conversation.thread(for: button)
        markRead(shown.filter { $0.unseen(by: conversation.me) }.map(\.id), via: "chat")
    }

    /// A Pager push came in while the app is open: a page, a reply or a Done shows on Pager with its
    /// rhythm; an update, once a page is done or canceled, only changes the conversation, which is
    /// read again.
    /// A Pager push came in with the app in front. `quietly`, into the chat on screen: one light tap,
    /// as a message into the conversation open in Messages.
    func arrived(_ page: PagePayload, quietly: Bool = false) {
        // A canceled page's voice message, not played yet, never plays.
        if page.kind == .cancel, let voice = lastVoice, voice.id == page.id { expireVoice(voice) }
        if page.kind != .update, page.kind != .cancel, page.kind != .reaction {
            received(page)
            // A page taps its rhythm, to be answered; a ✅ Done taps once.
            if quietly {
                WKInterfaceDevice.current().play(.click)
            } else if page.kind == .done {
                WKInterfaceDevice.current().play(.success)
            } else {
                Self.playPageHaptic()
            }
        } else if page.kind == .reaction, quietly {
            WKInterfaceDevice.current().play(.click)
        }
        loadConversation()
    }

    /// Marks page `pageID` done: LF Hub tells its sender, and its alert here goes. A page someone
    /// else marked done first counts as done.
    @discardableResult
    func markDone(_ pageID: String) async -> WatchHub.DoneResult {
        let result = await WatchHub.shared.done(pageID: pageID)
        switch result {
        case .done, .already, .canceled:
            PagerFollowUps.stop(pageID: pageID)
            PagerReplies.removeAlert(pageID: pageID)
            conversation = conversation?.markingDone(pageID, name: "You")
            if let reply, reply.pageID == PagerID.normalized(pageID) {
                PagerAppGroup.reply = nil
                self.reply = nil
            }
        case .failed:
            break
        }
        loadConversation()
        return result
    }

    /// Cancels page `pageID`, which this person sent, while no one has marked it done: LF Hub tells
    /// the people it went to, as loud as the page.
    func cancel(_ pageID: String) async -> WatchHub.CancelResult {
        let result = await WatchHub.shared.cancel(pageID: pageID)
        if result == .canceled { conversation = conversation?.markingCanceled(pageID) }
        loadConversation()
        return result
    }

    /// ✅ Done on a page's alert. When it cannot be marked done, an alert says so, since the app may
    /// not be open to show it.
    func done(_ page: PagePayload) async {
        guard case let .failed(why) = await markDone(page.pageID) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Not marked done"
        content.body = "\(settings.label(for: page.from) ?? page.fromName): \(page.text ?? "Page"). \(why)."
        content.sound = .default
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: "lfpage-done-\(page.id)", content: content, trigger: nil))
    }

    /// Reads the page waiting again: the notification extension keeps the ones that come in. Reads
    /// the conversation again too.
    func refresh() {
        loadConversation()
        reply = PagerAppGroup.reply
        if let voice = PagerAppGroup.lastVoice, !PagerVoiceFiles.playable(voice) { expireVoice(voice) }
        lastVoice = PagerAppGroup.lastVoice
        PagerVoiceFiles.removeOld()
        // Voice pages' alerts go once their messages played or five minutes passed.
        removeVoiceAlerts {
            PagerAppGroup.wasPlayed($0.pageID) || Date().timeIntervalSince($0.at) >= PagerVoiceFiles.lifetime
        }
        // Opening the app with a voice message waiting: Pager shows on its sender and plays it.
        if WKApplication.shared().applicationState == .active, let voice = lastVoice, PagerVoiceFiles.playable(voice) {
            showAndPlay(voice)
        }
    }

    func received(_ page: PagePayload) {
        PagerAppGroup.received(page)
        reply = PagerAppGroup.reply
        lastVoice = PagerAppGroup.lastVoice
        // A voice message that comes in while the app is open plays at once, on Pager.
        if page.voice != nil, WKApplication.shared().applicationState == .active { showAndPlay(page) }
    }

    /// Pager shows, on the sender's button, and plays their voice message.
    private func showAndPlay(_ page: PagePayload) {
        focus = page.from
        openPending = true
        playVoice(page)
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
        guard let voice = page.voice, let hubURL = WatchHubAppGroup.hubURL, !fetching.contains(page.id) else { return }
        fetching.insert(page.id)
        Task {
            defer { fetching.remove(page.id) }
            guard await PagerVoiceFiles.fetch(voice, pageID: page.id, hubURL: hubURL) != nil,
                  PagerVoiceFiles.playable(page), PagerVoiceRecorder.shared.play(pageID: page.id)
            else { return }
            expireVoice(page)
        }
    }

    /// The voice message is done with: played, or older than five minutes. Its alert goes from
    /// Notification Center too.
    private func expireVoice(_ page: PagePayload) {
        PagerAppGroup.markPlayed(page.id)
        PagerVoiceFiles.remove(pageID: page.id)
        removeVoiceAlerts { $0.pageID == page.id }
        lastVoice = PagerAppGroup.lastVoice
    }

    /// Takes voice pages' alerts out of Notification Center, with the alerts that followed them.
    private func removeVoiceAlerts(where match: (PagerAppGroup.VoiceAlert) -> Bool) {
        let alerts = PagerAppGroup.takeVoiceAlerts(where: match)
        guard !alerts.isEmpty else { return }
        for alert in alerts {
            PagerFollowUps.stop(pageID: alert.pageID)
        }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: alerts.map(\.requestID))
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

    /// A page's alert, or a message's, was opened: Pager shows, in the chat it belongs in, and plays
    /// its voice message.
    func opened(_ page: PagePayload) {
        markRead([page.id], via: "opened")
        openChat = page
        received(page)
        openPending = true
        playVoice(page)
    }

    /// The button Pager starts on: the one that pages back the person who paged, else the first.
    var startIndex: Int {
        guard let reply else { return 0 }
        return settings.buttons.firstIndex { !$0.pagesEveryone && $0.target == reply.from } ?? 0
    }

    /// Pages the button's person, or everyone, with a voice message or a short message when there is
    /// one. A page that reaches the person waiting to be paged back answers their page.
    func page(_ button: PagerButton, voice: (clip: Data, ms: Int)? = nil, text: String? = nil,
              minutes: Int? = nil) async -> WatchHub.PageResult
    {
        let result = await WatchHub.shared.page(to: button.target, voice: voice, text: text, minutes: minutes)
        guard case .sent = result else { return result }
        paged(button.target) { button.pages($0) }
        loadConversation()
        return result
    }

    /// A Quick Reply, or one said or typed with Reply…, on a page's alert: pages the sender back
    /// with it, as a reply to the page. When it cannot go, an alert says so, since the app may not be
    /// open to show it.
    func reply(to page: PagePayload, text: String) async {
        let result = await WatchHub.shared.page(to: page.from, text: text, about: page.pageID)
        switch result {
        case .sent:
            paged(page.from) { $0 == page.from }
            loadConversation()
        case let .failed(why):
            let content = UNMutableNotificationContent()
            content.title = "Reply not sent"
            content.body = "\(settings.label(for: page.from) ?? page.fromName): \(text). \(why)."
            content.sound = .default
            try? await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: "lfpage-reply-\(page.id)", content: content, trigger: nil))
        }
    }

    /// A reply from the conversation, after a long press on a message: pages its sender back with
    /// `text`, as a reply to it.
    func reply(to message: PagerMessage, text: String) async -> WatchHub.PageResult {
        let result = await WatchHub.shared.page(to: message.from, text: text, about: message.id)
        if case .sent = result {
            paged(message.from) { $0 == message.from }
            loadConversation()
        }
        return result
    }

    /// This person's tapback on a message, from touching and holding it: `emoji`, or off with nil. It
    /// shows at once; LF Hub tells whoever sent the message, or, on one's own, those it went to.
    /// Fork: answers page `pageID` yes or no, 👍 or 👎: LF Hub marks it done with the answer and tells
    /// its sender, and its alert, and the alerts that follow it, go.
    func answer(pageID: String, emoji: String) async -> Bool {
        let before = conversation
        conversation = conversation?.reacting(pageID, emoji: emoji)
        guard await WatchHub.shared.react(id: pageID, emoji: emoji) else {
            conversation = before
            return false
        }
        PagerFollowUps.stop(pageID: pageID)
        PagerReplies.removeAlert(pageID: pageID)
        conversation = conversation?.markingDone(pageID, name: "You")
        if let reply, reply.pageID == PagerID.normalized(pageID) {
            PagerAppGroup.reply = nil
            self.reply = nil
        }
        return true
    }

    /// Fork: 👍 Yes or 👎 No on a question's alert answers it, the app unopened; it says so when it
    /// could not.
    func answer(_ page: PagePayload, emoji: String) async {
        guard !(await answer(pageID: page.pageID, emoji: emoji)) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Not answered"
        content.body = "\(settings.label(for: page.from) ?? page.fromName): \(page.text ?? "Page"). Open Pager to answer."
        content.sound = .default
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: "lfpage-answer-\(page.id)", content: content, trigger: nil))
    }

    func react(_ message: PagerMessage, emoji: String?) async -> Bool {
        let before = conversation
        conversation = conversation?.reacting(message.id, emoji: emoji)
        guard await WatchHub.shared.react(id: message.id, emoji: emoji) else {
            conversation = before
            return false
        }
        return true
    }

    /// A page went to `target`: it is noted, and the page waiting from someone it reached is answered.
    private func paged(_ target: String, reaches: (String) -> Bool) {
        lastPages[target] = Date()
        UserDefaults.standard.set(lastPages, forKey: Self.lastPagesKey)
        if let reply, reaches(reply.from) {
            PagerFollowUps.stop(pageID: reply.id)
            PagerAppGroup.reply = nil
            self.reply = nil
        }
    }
}

/// Fork: the notification categories of a page on the watch, and of a reply: ✅ Done on a page's,
/// then the Quick Replies and Reply…, which answer without opening the app. A tap on the alert opens
/// Pager.
enum WatchPagerAlerts {
    /// Open Pager, which pages' alerts offered before the Quick Replies; still answered.
    static let openAction = "lfhub.page.open"

    static var categories: [UNNotificationCategory] {
        PagerReplies.categories(PagerAppGroup.settings.replies)
    }

    /// The page an answer to its alert opens: a tap on it or Open Pager. Nil for anything else.
    static func opened(_ response: UNNotificationResponse) -> PagePayload? {
        guard response.actionIdentifier == openAction
            || response.actionIdentifier == UNNotificationDefaultActionIdentifier
        else { return nil }
        return PagePayload(userInfo: response.notification.request.content.userInfo)
    }
}

/// Fork: Pager voice on the watch: the chirp as a press counts, then the message, recorded while the
/// Pager button stays down, listening for speech; and the ones that come in, played. Clips are AAC,
/// one channel, 16 kHz, about 4 KB a second, at most 30 seconds, well under what LF Hub takes.
@MainActor
final class PagerVoiceRecorder {
    static let shared = PagerVoiceRecorder()

    /// The longest message; recording stops by itself then.
    nonisolated static let longest: TimeInterval = 30
    /// Shorter than this is not sent as a voice message.
    nonisolated static let shortest: TimeInterval = 0.2

    private var recorder: AVAudioRecorder?
    private var startedAt: Date?
    private var player: AVAudioPlayer?
    private var playingPage: String?
    private var chirpPlayer: AVAudioPlayer?
    /// Gives the audio session back once the chirp has played.
    private var releasing: Task<Void, Never>?
    /// Starts recording once the chirp has played.
    private var recordTask: Task<Void, Never>?
    /// Reads the meter while recording.
    private var meterTask: Task<Void, Never>?
    /// How long the meter has read speech, and the loudest it read, in dB.
    private var spoken: TimeInterval = 0
    private(set) var loudest: Float?

    /// Whether the message so far has had speech in it (PagerPress.speechLevel).
    var heardSpeech: Bool { spoken >= PagerPress.speechTime }

    private var file: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("pager-voice.m4a")
    }

    /// Whether Pager may use the microphone, asking the first time.
    func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    /// Whether Pager may use the microphone, without asking.
    var microphoneGranted: Bool {
        AVAudioApplication.shared.recordPermission == .granted
    }

    /// A press counted: the chirp plays, and once it has, the message records, when Pager may use the
    /// microphone. Without it, the press goes as a page.
    func begin() {
        cancel()
        chirp()
        guard microphoneGranted else { return }
        releasing?.cancel()
        releasing = nil
        recordTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerPress.afterChirp * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self.recordTask = nil
            self.startRecording()
        }
    }

    /// The Pager beep, out loud: a press counted, or a page went by Double Tap.
    func chirp() {
        stopPlaying()
        guard let url = Bundle.main.url(forResource: "Pager_Beep", withExtension: "wav"),
              let player = try? AVAudioPlayer(contentsOf: url)
        else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        player.volume = PagerPress.chirpVolume // Fork: quieter on the device that pages
        guard player.play() else {
            deactivate()
            return
        }
        chirpPlayer = player
        releaseAfterChirp()
    }

    /// Gives the audio session back, once the chirp has played.
    private func release() {
        if chirpPlayer?.isPlaying == true {
            releaseAfterChirp()
        } else {
            chirpPlayer = nil
            deactivate()
        }
    }

    /// The audio session goes back once the chirp has played, unless a recording took it up.
    private func releaseAfterChirp() {
        releasing?.cancel()
        releasing = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerPress.afterChirp * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self.releasing = nil
            self.chirpPlayer = nil
            if self.recorder == nil, self.recordTask == nil, self.player == nil { self.deactivate() }
        }
    }

    /// Records until `finish` or `cancel`, at most `longest`, reading the meter for speech.
    private func startRecording() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            return
        }
        try? FileManager.default.removeItem(at: file)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        guard let recorder = try? AVAudioRecorder(url: file, settings: settings) else {
            deactivate()
            return
        }
        recorder.isMeteringEnabled = true
        guard recorder.record(forDuration: Self.longest) else {
            deactivate()
            return
        }
        self.recorder = recorder
        startedAt = Date()
        meterTask = Task { @MainActor in
            while !Task.isCancelled, self.recorder === recorder {
                recorder.updateMeters()
                let level = recorder.averagePower(forChannel: 0)
                self.loudest = max(self.loudest ?? level, level)
                if level >= PagerPress.speechLevel { self.spoken += PagerPress.meterInterval }
                try? await Task.sleep(nanoseconds: UInt64(PagerPress.meterInterval * 1_000_000_000))
            }
        }
    }

    /// Stops: with `keep`, the clip and its length in milliseconds, or nil when nothing long enough
    /// was recorded; without it, the clip is dropped.
    func finish(keep: Bool) -> (clip: Data, ms: Int)? {
        stopListening()
        guard let recorder, let startedAt else {
            release()
            return nil
        }
        let seconds = min(Date().timeIntervalSince(startedAt), Self.longest)
        recorder.stop()
        self.recorder = nil
        self.startedAt = nil
        deactivate()
        guard keep, seconds >= Self.shortest, let clip = try? Data(contentsOf: file), !clip.isEmpty else {
            recorder.deleteRecording()
            return nil
        }
        try? FileManager.default.removeItem(at: file)
        return (clip, Int(seconds * 1000))
    }

    /// Stops the chirp's wait and any recording, and drops the clip.
    func cancel() {
        let waiting = recordTask != nil
        stopListening()
        spoken = 0
        loudest = nil
        guard let recorder else {
            if waiting { release() }
            return
        }
        recorder.stop()
        recorder.deleteRecording()
        self.recorder = nil
        startedAt = nil
        deactivate()
    }

    private func stopListening() {
        recordTask?.cancel()
        recordTask = nil
        meterTask?.cancel()
        meterTask = nil
    }

    /// Plays the page's voice message, unless it is playing already, and drops its file, so it
    /// plays once; false when there is none.
    @discardableResult
    func play(pageID: String) -> Bool {
        if playingPage == pageID, player?.isPlaying == true { return true }
        guard recorder == nil, let url = PagerVoiceFiles.saved(for: pageID),
              let clip = try? Data(contentsOf: url)
        else { return false }
        stopPlaying()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        guard let player = try? AVAudioPlayer(data: clip, fileTypeHint: AVFileType.m4a.rawValue) else { return false }
        player.volume = 1
        guard player.play() else { return false }
        // Heard: the file goes as the message starts playing, kept for the chat, which plays it again.
        _ = PagerChatVoice.save(clip, for: pageID)
        PagerVoiceFiles.remove(pageID: pageID)
        self.player = player
        playingPage = pageID
        return true
    }

    /// Plays a voice message in the chat from its kept clip (PagerChatVoice), which stays: how long it
    /// plays, or nil when it cannot. Not while recording.
    func play(file url: URL) -> TimeInterval? {
        guard recorder == nil, let clip = try? Data(contentsOf: url) else { return nil }
        stopPlaying()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        guard let player = try? AVAudioPlayer(data: clip, fileTypeHint: AVFileType.m4a.rawValue) else { return nil }
        player.volume = 1
        guard player.play() else { return nil }
        self.player = player
        playingPage = url.deletingPathExtension().lastPathComponent
        return player.duration
    }

    func stopPlaying() {
        player?.stop()
        player = nil
        playingPage = nil
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Fork: a person Pager pages, for Siri, Shortcuts and the Ultra's Action button: one of the watch's
/// Pager buttons, a person or Everyone.
struct WatchPagerPersonEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Pager Person"
    static var defaultQuery = WatchPagerPersonQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct WatchPagerPersonQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WatchPagerPersonEntity] {
        await Self.people().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [WatchPagerPersonEntity] {
        await Self.people()
    }

    @MainActor
    private static func people() -> [WatchPagerPersonEntity] {
        WatchPager.shared.settings.buttons.map { button in
            WatchPagerPersonEntity(id: button.target, name: button.label.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

/// Fork: "Page Mom in LoopFollow" on the watch: pages one of its Pager people, or Everyone, at once,
/// from Siri, a shortcut, or the Action button set to run one, with a hand full.
struct WatchPagerPageIntent: AppIntent {
    static var title: LocalizedStringResource = "Page Someone"
    static var description = IntentDescription("Pages a person, or everyone, with LoopFollow's Pager.")

    @Parameter(title: "Person", requestValueDialog: "Who should LoopFollow page?")
    var person: WatchPagerPersonEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Page \(\.$person)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = person.id
        guard let button = await MainActor.run(body: { WatchPager.shared.settings.buttons.first { $0.target == target } })
        else {
            return .result(dialog: "\(person.name) isn't on this watch's Pager.")
        }
        switch await WatchPager.shared.page(button, minutes: PagerWindow.plain) {
        case .sent:
            return .result(dialog: "Paged \(person.name).")
        case let .failed(why):
            return .result(dialog: "Couldn't page \(person.name). \(why)")
        }
    }
}

/// Fork: the watch app's App Shortcuts: Pager, for Siri and the Action button.
struct WatchPagerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WatchPagerPageIntent(),
            phrases: ["Page \(\.$person) in \(.applicationName)", "Page someone in \(.applicationName)"],
            shortTitle: "Page Someone",
            systemImageName: "antenna.radiowaves.left.and.right"
        )
    }
}

/// Fork: plays voice messages in the watch's chat, one at a time: a tap plays one, its clip fetched
/// from LF Hub with the watch's own key the first time and kept for its day (PagerChatVoice), and a
/// tap again stops it.
@MainActor
final class WatchPagerChatPlayer: ObservableObject {
    static let shared = WatchPagerChatPlayer()

    struct Playing: Equatable {
        let id: String
        let start: Date
        let length: TimeInterval
    }

    @Published private(set) var playing: Playing?
    /// The message whose clip is on its way from LF Hub.
    @Published private(set) var loading: String?
    /// Messages that could not play when last tapped.
    @Published private(set) var failed: Set<String> = []
    private var ending: Task<Void, Never>?

    /// How message `id`'s voice row shows.
    func phase(_ id: String) -> PagerVoiceRow.Phase {
        if let playing, playing.id == id { return .playing(start: playing.start, length: playing.length) }
        if loading == id { return .loading }
        return failed.contains(id) ? .failed : .idle
    }

    /// Plays the message's voice message, or stops it while it plays.
    func toggle(_ message: PagerMessage) {
        if playing?.id == message.id {
            stop()
            return
        }
        guard loading == nil else { return }
        let id = message.id
        loading = id
        Task {
            let file = await Self.clip(id)
            loading = nil
            guard let file, let length = PagerVoiceRecorder.shared.play(file: file) else {
                failed.insert(id)
                WKInterfaceDevice.current().play(.failure)
                return
            }
            failed.remove(id)
            playing = Playing(id: id, start: Date(), length: length)
            ending?.cancel()
            ending = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(length * 1_000_000_000))
                guard !Task.isCancelled, let self, self.playing?.id == id else { return }
                self.playing = nil
            }
        }
    }

    func stop() {
        ending?.cancel()
        if playing != nil { PagerVoiceRecorder.shared.stopPlaying() }
        playing = nil
    }

    /// The message's clip: kept since it last played, or fetched from LF Hub now.
    private static func clip(_ id: String) async -> URL? {
        if let saved = PagerChatVoice.saved(id) { return saved }
        guard let data = await WatchHub.shared.pagerVoice(id) else { return nil }
        return PagerChatVoice.save(data, for: id)
    }
}

/// Fork: LF Hub's users' photos on the watch, read from LF Hub with the watch's own key and kept by
/// each user's hub id, for Pager's message button: the person's photo, or Everyone's around it.
@MainActor
final class WatchPeoplePhotos: ObservableObject {
    static let shared = WatchPeoplePhotos()

    @Published private(set) var images: [String: UIImage] = [:]
    private var readAt: Date?
    /// How often Pager reads the photos again.
    private static let every: TimeInterval = 15 * 60
    private static let versionsKey = "pagerPhotoVersions"

    private var versions: [String: Double] {
        get { (UserDefaults.standard.dictionary(forKey: Self.versionsKey) as? [String: Double]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.versionsKey) }
    }

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("PagerPhotos", isDirectory: true)
    }

    private init() {
        for id in versions.keys {
            if let image = UIImage(contentsOfFile: Self.file(id).path) { images[id] = image }
        }
    }

    private static func file(_ id: String) -> URL {
        folder.appendingPathComponent(id + ".jpg")
    }

    /// The photo of the user `id` (a hub id); nil without one.
    func image(for id: String) -> UIImage? {
        images[PagerID.normalized(id)]
    }

    /// Reads the users' photos from LF Hub, at most every 15 minutes unless `now`, fetching only
    /// those that changed.
    func refresh(now: Bool = false) async {
        if !now, let readAt, Date().timeIntervalSince(readAt) < Self.every { return }
        readAt = Date()
        guard let users = await WatchHub.shared.users() else { return }
        var known = versions
        for user in users {
            let id = PagerID.normalized(user.id)
            guard let version = user.photo else {
                if known.removeValue(forKey: id) != nil {
                    images[id] = nil
                    try? FileManager.default.removeItem(at: Self.file(id))
                }
                continue
            }
            if known[id] == version, images[id] != nil { continue }
            guard let data = await WatchHub.shared.userPhoto(user.id), let image = UIImage(data: data) else { continue }
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try? data.write(to: Self.file(id), options: .atomic)
            images[id] = image
            known[id] = version
        }
        versions = known
    }
}

