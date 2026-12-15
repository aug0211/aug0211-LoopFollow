// LoopFollow
// CriticalAlarms.swift

// Fork-only: which alarms arrive as iOS critical alerts. Kept in the App Group
// by alarm id, so the notification service extension marks LF Hub alarms
// critical too, and out of Alarm.swift so upstream changes there merge cleanly.

import Foundation
import UserNotifications

enum CriticalAlarms {
    private static let key = "lf.criticalAlarmIDs"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: AppGroupID.current()) }

    static func isCritical(_ alarmID: UUID) -> Bool {
        ids.contains(alarmID.uuidString)
    }

    static func setCritical(_ critical: Bool, for alarmID: UUID) {
        var current = ids
        if critical {
            current.insert(alarmID.uuidString)
        } else {
            current.remove(alarmID.uuidString)
        }
        defaults?.set(Array(current).sorted(), forKey: key)
    }

    private static var ids: Set<String> {
        Set(defaults?.stringArray(forKey: key) ?? [])
    }

    /// The ids of the alarms marked critical, sorted, for LF Hub: the hub sends such an alarm as a
    /// critical alert, to the phone and to its watch.
    static var criticalIDs: [String] {
        ids.sorted()
    }

    /// Delivers the notification as a critical alert, through Do Not Disturb, Focus
    /// and the silent switch, with iOS's critical alert sound. Without the user's
    /// critical alert permission iOS delivers it as a normal alert.
    static func makeCritical(_ content: UNMutableNotificationContent) {
        content.interruptionLevel = .critical
        content.sound = .defaultCritical
    }
}
