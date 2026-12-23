// LoopFollow
// MealReminder.swift

// Compiled into every target. The AlarmKit metadata at the end is iOS only.

import Foundation

#if os(iOS) && canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    import AlarmKit
#endif

/// "Remind me to eat": when Trio confirms a remote meal or bolus sent with a reminder,
/// the device that sent it rings that many minutes later: the iPhone as an alarm, or the
/// watch as a watch alarm backed by alerts. The minutes, and which device rings, travel at the end of the
/// command's id, which Trio echoes in its reply, so the reply alone is enough to start
/// the reminder, also when LoopFollow is not running.
enum MealReminder {
    static let minutesRange = 1 ... 60
    static let defaultPresets = [15, 30]
    static let maxPresets = 3

    /// Separates the command's UUID from the reminder: "<UUID>.mr15" for a reminder the
    /// iPhone rings, "<UUID>.mw15" for one the watch that sent the command rings.
    private static let commandIDMarker = ".m"
    private static let phoneMarker: Character = "r"
    private static let watchMarker: Character = "w"

    /// A command id for a meal or bolus command, carrying `minutes` when a reminder is set.
    /// `ringsOnWatch` marks a command the watch sends: the watch rings its reminder, not the iPhone.
    static func commandID(reminderMinutes minutes: Int?, ringsOnWatch: Bool = false, uuid: UUID = UUID()) -> String {
        guard let minutes, minutesRange.contains(minutes) else { return uuid.uuidString }
        return uuid.uuidString + commandIDMarker + String(ringsOnWatch ? watchMarker : phoneMarker) + String(minutes)
    }

    /// The reminder minutes a command id carries, or nil.
    static func minutes(inCommandID commandID: String) -> Int? {
        reminder(inCommandID: commandID)?.minutes
    }

    /// Whether the watch rings the reminder a command id carries, rather than the iPhone.
    static func ringsOnWatch(commandID: String) -> Bool {
        reminder(inCommandID: commandID)?.ringsOnWatch ?? false
    }

    private static func reminder(inCommandID commandID: String) -> (minutes: Int, ringsOnWatch: Bool)? {
        guard let marker = commandID.range(of: commandIDMarker, options: .backwards) else { return nil }
        let rest = commandID[marker.upperBound...]
        guard let device = rest.first, device == phoneMarker || device == watchMarker else { return nil }
        let digits = rest.dropFirst()
        guard !digits.isEmpty, digits.count <= 2, digits.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              let minutes = Int(digits), minutesRange.contains(minutes)
        else { return nil }
        return (minutes, device == watchMarker)
    }

    /// When the watch alerts for a reminder, after the time it is due: then, and twice more
    /// a minute apart until one is answered.
    static let watchAlertOffsets: [TimeInterval] = [0, 60, 120]

    /// The identifiers of the watch's alerts for the reminder of `commandID`.
    static func watchAlertIDs(forCommandID commandID: String) -> [String] {
        watchAlertOffsets.indices.map { "mealReminder.\(commandID).\($0 + 1)" }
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

    /// The most carbs (g) and insulin (U) a reminder shows. A reminder another device set comes
    /// through LF Hub: whatever it lists, the numbers drawn stay ones that can be drawn.
    static let maxShownCarbs = 9999.0
    static let maxShownBolus = 999.0

    /// Carbs as shown: whole grams, within `maxShownCarbs`.
    static func shownCarbs(_ carbs: Double) -> Int {
        guard carbs.isFinite, carbs > 0 else { return 0 }
        return Int(min(carbs, maxShownCarbs).rounded())
    }

    /// "45 g · 2.40 U", leaving out a part that is zero.
    static func summary(carbs: Double, bolus: Double) -> String {
        var parts: [String] = []
        if shownCarbs(carbs) > 0 { parts.append("\(shownCarbs(carbs)) g") }
        if bolus.isFinite, bolus > 0 { parts.append(String(format: "%.2f U", min(bolus, maxShownBolus))) }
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
    /// When its alarm was stopped on this iPhone: it no longer reads Time to eat.
    var answeredAt: Date?
    /// The name of whoever set it, on another device, for a reminder LF Hub shares with this one
    /// (`MealReminderSharing`); nil for one this device, or its watch, set.
    var setBy: String?
    /// When it was hidden on this device: it no longer shows here, and the other devices still show it.
    var hiddenAt: Date?
    /// Whether this device rings its alarm for it, once that was chosen; nil before (`ringsHere`).
    var alarmOn: Bool?

    var fireDate: Date? {
        confirmedAt.map { $0.addingTimeInterval(TimeInterval(minutes * 60)) }
    }

    var isWaiting: Bool { confirmedAt == nil && endedAt == nil }

    func isCountingDown(at now: Date) -> Bool {
        guard endedAt == nil, let fireDate else { return false }
        return fireDate > now
    }

    var summary: String { MealReminder.summary(carbs: carbs, bolus: bolus) }

    /// Whether the watch that sent the command rings this reminder; the iPhone then only shows it.
    var ringsOnWatch: Bool { MealReminder.ringsOnWatch(commandID: commandID) }

    /// Whether another device set it; this one shows it, and rings for it only once asked to.
    var isShared: Bool { setBy != nil }

    /// Whether this device rings its alarm for it. Until chosen: for one it set itself, unless the
    /// watch rings it; never for one another device set.
    var ringsHere: Bool { alarmOn ?? (setBy == nil && !ringsOnWatch) }

    /// The identifier of the notification that stands in for the alarm without AlarmKit.
    var notificationID: String { "mealReminder.\(commandID)" }

    /// A reminder cancelled before its record arrived (the other device cancelled it), kept
    /// ended so that Trio's reply does not start it.
    static func cancelled(commandID: String, at date: Date) -> MealReminderRecord {
        var record = MealReminderRecord(commandID: commandID, commandType: "",
                                        minutes: MealReminder.minutes(inCommandID: commandID) ?? 0,
                                        carbs: 0, bolus: 0, sentAt: date)
        record.endedAt = date
        return record
    }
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
        postChanged()
    }

    /// The Darwin notification that tells LoopFollow, while it runs, that the notification service
    /// extension (or the app itself) changed the reminders. Named for this build's App Group.
    static var changedNotificationName: String { "\(AppGroupID.current()).mealRemindersChanged" }

    private static func postChanged() {
        #if os(iOS)
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                 CFNotificationName(changedNotificationName as CFString), nil, nil, true)
        #endif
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
