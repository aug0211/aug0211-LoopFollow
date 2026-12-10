// LoopFollow
// MealReminder.swift

// Compiled into every target. The AlarmKit metadata at the end is iOS only.

import Foundation

#if os(iOS) && canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    import AlarmKit
#endif

/// "Remind me to eat": when Trio confirms a remote meal or bolus sent with a reminder,
/// the iPhone that sent it, or whose watch sent it, rings an alarm that many minutes
/// later. The minutes travel at the end of the command's id, which Trio echoes in its
/// reply, so the reply alone is enough to start the reminder, also when LoopFollow is
/// not running and when the watch sent the command.
enum MealReminder {
    static let minutesRange = 1 ... 60
    static let defaultPresets = [15, 30]
    static let maxPresets = 3

    /// Separates the command's UUID from the reminder minutes: "<UUID>.mr15".
    private static let commandIDMarker = ".mr"

    /// A command id for a meal or bolus command, carrying `minutes` when a reminder is set.
    static func commandID(reminderMinutes minutes: Int?, uuid: UUID = UUID()) -> String {
        guard let minutes, minutesRange.contains(minutes) else { return uuid.uuidString }
        return uuid.uuidString + commandIDMarker + String(minutes)
    }

    /// The reminder minutes a command id carries, or nil.
    static func minutes(inCommandID commandID: String) -> Int? {
        guard let marker = commandID.range(of: commandIDMarker, options: .backwards) else { return nil }
        let digits = commandID[marker.upperBound...]
        guard !digits.isEmpty, digits.count <= 2, digits.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              let minutes = Int(digits), minutesRange.contains(minutes)
        else { return nil }
        return minutes
    }

    /// The UUID a command id starts with: the reminder's alarm takes it, so every handler
    /// of the same reply arrives at the same alarm.
    static func alarmID(forCommandID commandID: String) -> UUID? {
        UUID(uuidString: String(commandID.prefix(36)))
    }

    /// Presets kept usable: in range, without repeats, ascending, at most `maxPresets`.
    static func sanitizedPresets(_ presets: [Int]) -> [Int] {
        Array(Set(presets.filter { minutesRange.contains($0) })).sorted().prefix(maxPresets).map { $0 }
    }

    /// "45 g · 2.40 U", leaving out a part that is zero.
    static func summary(carbs: Double, bolus: Double) -> String {
        var parts: [String] = []
        if carbs > 0 { parts.append("\(Int(carbs.rounded())) g") }
        if bolus > 0 { parts.append(String(format: "%.2f U", bolus)) }
        return parts.joined(separator: " · ")
    }
}

/// A reminder for one command: waiting for Trio's reply, counting down, or ended.
struct MealReminderRecord: Codable, Equatable {
    let commandID: String
    /// Trio's command type: "meal" or "bolus".
    let commandType: String
    let minutes: Int
    var carbs: Double
    var bolus: Double
    let sentAt: Date
    /// When Trio confirmed the command; the countdown starts here. Nil while waiting.
    var confirmedAt: Date?
    /// When it was cancelled or the command failed. An ended reminder is kept for a while
    /// so a reply read again (a delivered notification, a second handler) does not start it again.
    var endedAt: Date?
    /// Whether it rings as an AlarmKit alarm (with the countdown) rather than a notification.
    var ringsAsAlarm: Bool?

    var fireDate: Date? {
        confirmedAt.map { $0.addingTimeInterval(TimeInterval(minutes * 60)) }
    }

    var isWaiting: Bool { confirmedAt == nil && endedAt == nil }

    func isCountingDown(at now: Date) -> Bool {
        guard endedAt == nil, let fireDate else { return false }
        return fireDate > now
    }

    var summary: String { MealReminder.summary(carbs: carbs, bolus: bolus) }

    /// The identifier of the notification that stands in for the alarm without AlarmKit.
    var notificationID: String { "mealReminder.\(commandID)" }
}

/// The reminders, in the App Group's defaults so the app and its notification service
/// extension share them.
enum MealReminderStore {
    private static let key = "mealReminders"

    /// A reply waits this long for its reminder; an ended or rung reminder is kept this long.
    static let waitLimit: TimeInterval = 15 * 60
    static let keepLimit: TimeInterval = 3 * 3600

    private static var defaults: UserDefaults? { UserDefaults(suiteName: AppGroupID.current()) }

    static func load(now: Date = Date()) -> [MealReminderRecord] {
        guard let data = defaults?.data(forKey: key),
              let records = try? JSONDecoder().decode([MealReminderRecord].self, from: data)
        else { return [] }
        return pruned(records, now: now)
    }

    static func save(_ records: [MealReminderRecord], now: Date = Date()) {
        let kept = pruned(records, now: now)
        if kept.isEmpty {
            defaults?.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(kept) {
            defaults?.set(data, forKey: key)
        }
    }

    /// Replaces the record with the same command id, or adds it.
    static func upsert(_ record: MealReminderRecord, into records: inout [MealReminderRecord]) {
        if let index = records.firstIndex(where: { $0.commandID == record.commandID }) {
            records[index] = record
        } else {
            records.append(record)
        }
    }

    static func pruned(_ records: [MealReminderRecord], now: Date) -> [MealReminderRecord] {
        records.filter { record in
            if let endedAt = record.endedAt { return now.timeIntervalSince(endedAt) < keepLimit }
            if let fireDate = record.fireDate { return now.timeIntervalSince(fireDate) < keepLimit }
            return now.timeIntervalSince(record.sentAt) < waitLimit
        }
    }
}

/// The parts of Trio's reply to a meal or bolus command that the reminder reads.
struct MealReminderReplyInfo: Equatable, Sendable {
    static let commandTypes: Set<String> = ["meal", "bolus"]

    let succeeded: Bool
    /// Trio's command type: "meal" or "bolus".
    let commandType: String
    /// Echoed by a Trio that supports the reminder; nil from an older one.
    let commandID: String?
    /// Trio's reason, for a failure.
    let message: String?

    init(succeeded: Bool, commandType: String, commandID: String?, message: String?) {
        self.succeeded = succeeded
        self.commandType = commandType
        self.commandID = commandID
        self.message = message
    }

    /// Nil for a push that is not a reply to a meal or bolus command.
    init?(userInfo: [AnyHashable: Any]) {
        guard let status = userInfo["command_status"] as? String,
              let type = userInfo["command_type"] as? String, Self.commandTypes.contains(type)
        else { return nil }
        let alert = (userInfo["aps"] as? [String: Any])?["alert"] as? [String: Any]
        let commandID = userInfo["command_id"] as? String
        self.init(
            succeeded: status == "success",
            commandType: type,
            commandID: commandID.flatMap { $0.isEmpty ? nil : $0 },
            message: (alert?["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        )
    }
}

/// What a reply from Trio to a meal or bolus command does to the reminders.
enum MealReminderReply: Equatable {
    /// Start the countdown of this reminder; its `confirmedAt` is set.
    case arm(MealReminderRecord)
    /// The command failed: end this reminder, and stop its alarm if it counts down.
    case cancel(MealReminderRecord, reason: String)

    /// The reply's effect, or nil when it concerns no reminder. A bolus gets two successful
    /// replies, "Initiating bolus..." and "Bolus started": the first starts the countdown and
    /// the second changes nothing. A failure, also one after the first reply, cancels it.
    /// A reply without a command id, from a Trio that does not echo it, goes to the newest
    /// reminder waiting for a command of its type.
    static func action(for reply: MealReminderReplyInfo, records: [MealReminderRecord], receivedAt: Date) -> MealReminderReply? {
        var record: MealReminderRecord?
        if let commandID = reply.commandID {
            record = records.first { $0.commandID == commandID }
            if record == nil, let minutes = MealReminder.minutes(inCommandID: commandID) {
                // Sent by the watch, or this phone's record of it is gone: the id carries the minutes.
                record = MealReminderRecord(commandID: commandID, commandType: reply.commandType, minutes: minutes,
                                            carbs: 0, bolus: 0, sentAt: receivedAt)
            }
        } else {
            record = records
                .filter { $0.commandType == reply.commandType && $0.isWaiting }
                .filter { (-60 ..< MealReminderStore.waitLimit).contains(receivedAt.timeIntervalSince($0.sentAt)) }
                .max { $0.sentAt < $1.sentAt }
        }
        guard var record, record.endedAt == nil else { return nil }

        if reply.succeeded {
            guard record.confirmedAt == nil else { return nil }
            record.confirmedAt = receivedAt
            return .arm(record)
        }
        return .cancel(record, reason: reply.message ?? "Trio reported a failure.")
    }
}

#if os(iOS) && canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    /// What the meal reminder's countdown on the Lock Screen and in the Dynamic Island shows.
    @available(iOS 26, *)
    struct MealReminderMetadata: AlarmMetadata {
        let carbs: Double
        let bolus: Double
    }
#endif
