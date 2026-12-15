// LoopFollow
// CriticalAlarmRinger.swift

// Fork-only: an alarm set to Critical Alert sounds only as iOS critical alerts, with
// the iOS critical alert sound and without its own tone. Alarm.trigger hands such an
// alarm here. A repeating alarm alerts again while it stays the current alarm; each
// alert replaces the previous one, so Notification Center holds one, with the latest BG.

import Foundation
import UserNotifications

@MainActor
enum CriticalAlarmRinger {
    /// Seconds between alerts of a repeating alarm.
    nonisolated static let repeatInterval: TimeInterval = 10

    private static var ringing: Task<Void, Never>?
    private static var deliveredID: String?

    nonisolated static func ring(alarmID: UUID, title: String, body: String?, actionTitle: String,
                                 repeating: Bool)
    {
        Task { @MainActor in
            start(alarmID: alarmID, title: title, body: body, actionTitle: actionTitle, repeating: repeating)
        }
    }

    private static func start(alarmID: UUID, title: String, body: String?, actionTitle: String,
                              repeating: Bool)
    {
        ringing?.cancel()
        // The tone of an alarm this one replaced stops; only the critical sound plays.
        if Observable.shared.alarmSoundPlaying.value {
            AlarmSound.stop()
        }
        AlarmManager.registerNotificationCategories(snoozeTitle: actionTitle)
        post(title: title, body: body)
        guard repeating else { return }

        ringing = Task { @MainActor in
            while true {
                try? await Task.sleep(nanoseconds: UInt64(repeatInterval * 1_000_000_000))
                guard !Task.isCancelled, Observable.shared.currentAlarm.value == alarmID else { return }
                post(title: title, body: body)
            }
        }
    }

    private static func post(title: String, body: String?) {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        if let deliveredID {
            center.removeDeliveredNotifications(withIdentifiers: [deliveredID])
        }

        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = Observable.shared.bgText.value + " "
            + Observable.shared.directionText.value + " "
            + Observable.shared.deltaText.value
        if let body = BGWords.body(subtitle: content.subtitle, adding: body) {
            content.body = body
        }
        content.categoryIdentifier = "category"
        CriticalAlarms.makeCritical(content)

        let identifier = UUID().uuidString
        deliveredID = identifier
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}
