// LoopFollow
// CriticalAlarmRinger.swift

// Fork-only: an alarm set to Critical Alert sounds only as iOS critical alerts, with
// the iOS critical alert sound and without its own tone. Alarm.trigger hands such an
// alarm here. A repeating alarm alerts again on each new reading that still meets it,
// which AlarmManager.checkAlarms reports; each alert replaces the previous one, so
// Notification Center holds one, with the latest BG.

import Foundation
import UserNotifications

@MainActor
enum CriticalAlarmRinger {
    /// The repeating alarm that alerts again on new readings, and what it shows.
    private struct Repeating {
        let alarmID: UUID
        let title: String
        let body: String?
        /// The newest reading it alerted for; at first, when it fired.
        var alertedReading: Date
    }

    private static var repeating: Repeating?
    private static var deliveredID: String?

    nonisolated static func ring(alarmID: UUID, title: String, body: String?, actionTitle: String,
                                 repeating: Bool)
    {
        Task { @MainActor in
            start(alarmID: alarmID, title: title, body: body, actionTitle: actionTitle, repeating: repeating)
        }
    }

    /// The alarm check found the current alarm still met, with this as the latest reading.
    static func stillMet(alarmID: UUID, readingDate: Date?) {
        guard var current = repeating, current.alarmID == alarmID,
              Observable.shared.currentAlarm.value == alarmID,
              let readingDate, readingDate > current.alertedReading
        else { return }
        current.alertedReading = readingDate
        repeating = current
        post(title: current.title, body: current.body)
    }

    private static func start(alarmID: UUID, title: String, body: String?, actionTitle: String,
                              repeating isRepeating: Bool)
    {
        // The tone of an alarm this one replaced stops; only the critical sound plays.
        if Observable.shared.alarmSoundPlaying.value {
            AlarmSound.stop()
        }
        AlarmManager.registerNotificationCategories(snoozeTitle: actionTitle)
        post(title: title, body: body)
        repeating = isRepeating
            ? Repeating(alarmID: alarmID, title: title, body: body, alertedReading: Date())
            : nil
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
        CriticalAlarms.makeCritical(content)

        let identifier = UUID().uuidString
        deliveredID = identifier
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}
