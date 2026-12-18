// LoopFollow
// CriticalAlarmRinger.swift

// Fork-only: an alarm set to Critical Alert sounds only as iOS critical alerts, with
// the iOS critical alert sound and without its own tone. Alarm.trigger hands such an
// alarm here. It alerts once; each alert replaces the previous one, so Notification
// Center holds one, with the latest BG.

import Foundation
import UserNotifications

@MainActor
enum CriticalAlarmRinger {
    private static var deliveredID: String?

    nonisolated static func ring(title: String, body: String?, actionTitle: String) {
        Task { @MainActor in
            start(title: title, body: body, actionTitle: actionTitle)
        }
    }

    private static func start(title: String, body: String?, actionTitle: String) {
        // The tone of an alarm this one replaced stops; only the critical sound plays.
        if Observable.shared.alarmSoundPlaying.value {
            AlarmSound.stop()
        }
        AlarmManager.registerNotificationCategories(snoozeTitle: actionTitle)
        post(title: title, body: body)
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
        if let body = AlarmDetails.body(AlarmDetails.current(), adding: body) {
            content.body = body
        }
        content.categoryIdentifier = "category"
        AlarmQuickSnooze.useAlarmCategory(content)
        CriticalAlarms.makeCritical(content)

        let identifier = UUID().uuidString
        deliveredID = identifier
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}
