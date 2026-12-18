// LoopFollow
// CriticalAlarms.swift

// Fork-only: which alarms arrive as iOS critical alerts, and each alarm's Second
// Snooze. Kept in the App Group by alarm id, so the notification service extension
// marks LF Hub alarms critical too and gives Acknowledge to those that do not snooze,
// and out of Alarm.swift so upstream changes there merge cleanly.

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

/// Each alarm's own notification category, named by its id, with its Default Snooze, its Second
/// Snooze and Acknowledge; LF Hub names its pushes' categories the same way.
enum AlarmSnoozes {
    static let categoryPrefix = "lfhub-alarm-"
    private static let secondKey = "lf.secondSnooze"
    private static let acknowledgingKey = "lf.acknowledgingAlarmIDs"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: AppGroupID.current()) }

    static func category(_ alarmID: UUID) -> String {
        categoryPrefix + alarmID.uuidString
    }

    static func alarmID(category: String) -> UUID? {
        guard category.hasPrefix(categoryPrefix) else { return nil }
        return UUID(uuidString: String(category.dropFirst(categoryPrefix.count)))
    }

    /// The Second Snooze set for an alarm, in its snooze units; nil until set.
    static func second(_ alarmID: UUID) -> Int? {
        (defaults?.dictionary(forKey: secondKey)?[alarmID.uuidString] as? NSNumber)?.intValue
    }

    static func setSecond(_ units: Int, for alarmID: UUID) {
        var all = defaults?.dictionary(forKey: secondKey) ?? [:]
        all[alarmID.uuidString] = units
        defaults?.set(all, forKey: secondKey)
    }

    /// The alarms whose Default Snooze is 0: their system alarm reads Acknowledge.
    static func setAcknowledging(_ alarmIDs: [UUID]) {
        let ids = alarmIDs.map(\.uuidString).sorted()
        if defaults?.stringArray(forKey: acknowledgingKey) != ids {
            defaults?.set(ids, forKey: acknowledgingKey)
        }
    }

    /// Whether an alarm push in this category is one of an alarm that acknowledges rather than snoozes.
    static func acknowledges(category: String) -> Bool {
        guard let alarmID = alarmID(category: category) else { return false }
        return defaults?.stringArray(forKey: acknowledgingKey)?.contains(alarmID.uuidString) ?? false
    }
}
