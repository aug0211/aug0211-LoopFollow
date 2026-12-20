// LoopFollow
// NotificationService.swift

import Foundation
import UserNotifications

/// Runs for Trio's replies to the commands this watch sends, which Trio marks
/// `mutable-content` and sends to the watch as well as to the iPhone. A reply to a meal or
/// bolus sent with a meal reminder starts or cancels the reminder the watch rings, also
/// when the app is not running and the iPhone is not with the watch, and says so in the
/// reply's text. It also tells LF Hub that each of its alarms reached the watch. Other
/// notifications are left as they are.
final class NotificationService: UNNotificationServiceExtension {
    private let lock = NSLock()
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent?

    /// Hands the notification to the system once; whichever of the work and the expiry
    /// comes second does nothing.
    private func deliver(_ content: UNNotificationContent) {
        let handler = lock.withLock {
            defer { contentHandler = nil }
            return contentHandler
        }
        handler?(content)
    }

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void)
    {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        lock.withLock {
            self.contentHandler = contentHandler
            self.content = content
        }

        // Pager: a page, named as this watch's Pager names the sender, with its message, and kept so Pager opens on
        // the button that pages them back. A voice message is fetched and kept, for the app to play
        // as soon as it opens. A few more alerts follow a page or a reply, for more taps on the wrist;
        // a Done ("User: ✅ Done") comes once.
        if let page = PagePayload(userInfo: request.content.userInfo) {
            // A page's update, once it is done or its sender canceled it, takes the page's place
            // quietly, named as this watch names the people; the alerts that followed the page stop,
            // and a canceled page's voice message, not played yet, never plays.
            if page.kind == .update || page.kind == .cancel {
                PagerFollowUps.stop(pageID: page.id)
                if page.kind == .cancel {
                    if PagerAppGroup.lastVoice?.id == page.id { PagerAppGroup.markPlayed(page.id) }
                    PagerVoiceFiles.remove(pageID: page.id)
                }
                let alert = PagerAppGroup.alert(for: page)
                content.title = alert.title
                content.body = alert.body ?? ""
                deliver(content)
                return
            }
            // A tapback, "Loved “take 1 tab”", LF Hub's words, named as this watch names the person:
            // once, with nothing to answer and no more alerts to follow.
            if page.kind == .reaction {
                content.title = PagerAppGroup.alert(for: page).title
                deliver(content)
                return
            }
            PagerAppGroup.received(page)
            if page.voice != nil {
                PagerAppGroup.noteVoiceAlert(pageID: page.id, requestID: request.identifier, at: page.at)
            }
            // "Dad: take 1 tab": the message, split between title and body as the hub splits it. A
            // Done keeps the hub's body: what was done.
            let alert = PagerAppGroup.alert(for: page)
            content.title = alert.title
            if page.kind != .done { content.body = alert.body ?? "" }
            let userInfo = request.content.userInfo
            Task {
                // The hub is told the page reached this watch, so its sender sees it delivered.
                // Fork: off the wrist, locked, it says so, and the phone gets the page at once.
                async let delivered: Void = PagerDelivery.post(userInfo: userInfo, hubURL: WatchHubAppGroup.hubURL,
                                                               locked: WatchHubAppGroup.isLocked == true)
                if let voice = page.voice, let hubURL = WatchHubAppGroup.hubURL {
                    _ = await PagerVoiceFiles.fetch(voice, pageID: page.id, hubURL: hubURL)
                }
                await delivered
                // More taps follow a page, to be answered; a ✅ Done says what happened, once.
                if page.kind != .done { await PagerFollowUps.schedule(after: content, page: page) }
                self.deliver(content)
            }
            return
        }

        // An LF Hub alarm: the hub is told it arrived, so it stops sending it again. A watch that
        // has left the hub keeps it in the list quietly, as the iPhone does.
        if request.content.userInfo["lfhubAlarmId"] != nil {
            guard WatchHubAppGroup.hubURL != nil else {
                content.sound = nil
                content.interruptionLevel = .passive
                deliver(content)
                return
            }
            let userInfo = request.content.userInfo
            Task {
                await WatchHubAppGroup.sendReceipt(for: userInfo, locked: WatchHubAppGroup.isLocked == true) // Fork
                self.deliver(content)
            }
            return
        }

        guard let reply = MealReminderReplyInfo(userInfo: request.content.userInfo) else {
            deliver(content)
            return
        }
        Task {
            if let outcome = await WatchMealReminderAlerts.handleReply(reply, receivedAt: Date()), let note = outcome.note {
                content.body = content.body.isEmpty ? note : "\(content.body)\n\(note)"
            }
            self.deliver(content)
        }
    }

    override func serviceExtensionTimeWillExpire() {
        if let pending = lock.withLock({ self.content }) { deliver(pending) }
    }
}
