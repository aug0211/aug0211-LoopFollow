// LoopFollow
// MealReminderAlarm.swift

// Compiled into the app and into LoopFollowNotificationService: the extension starts a
// meal reminder from Trio's reply while LoopFollow is not running, the app does when the
// reply reaches it on screen, and the app cancels reminders.

import Foundation
import UserNotifications

#if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    import ActivityKit
    import AlarmKit
    import AppIntents
    import struct SwiftUI.Color
#endif

/// Rings the meal reminder as an AlarmKit alarm (iOS 26+, when allowed), which rings through
/// silent mode and Focus and alerts on a paired Apple Watch too. Otherwise a notification. A
/// reminder the watch sent is only recorded here: the watch rings it.
///
/// While the Standard Live Activity is on, its BG card counts the reminder down
/// (`MealCountdown.onBGCard`), so the alarm is a plain one at the time, with no card of its own.
/// Otherwise it is AlarmKit's countdown timer, whose card shows the countdown on the Lock
/// Screen and in the Dynamic Island. Stopping either marks the reminder answered.
///
/// With LF Hub a reminder another device set shows here too (`MealReminderSharing`), without an
/// alarm until this device turns its own on (`setAlarm`). Each device controls only itself: one
/// hides a reminder (`dismiss`) or answers it, and the others go on showing it.
enum MealReminderAlarm {
    /// What a reply did, for the log, and a line for the reply's own notification.
    struct Outcome: Sendable {
        let log: String
        let note: String?
    }

    /// Applies a reply from Trio to a meal or bolus command: starts or cancels the reminder
    /// it concerns. Nil when it concerns none. Replies are applied one at a time.
    static func handleReply(_ reply: MealReminderReplyInfo, receivedAt: Date) async -> Outcome? {
        let result = OutcomeBox()
        await queue.run { result.outcome = await apply(reply, receivedAt: receivedAt) }
        return result.outcome
    }

    /// Changes the stored reminders in turn with the replies being applied.
    static func update(_ change: @escaping @Sendable (inout [MealReminderRecord]) -> Void) async {
        await queue.run {
            var records = MealReminderStore.load()
            change(&records)
            MealReminderStore.save(records)
        }
    }

    // The app and its notification service extension both write the reminders, each a whole list
    // at a time. So the functions below make their system calls (stopping or setting an alarm)
    // first, and only then read the list, change it and save it at once.

    /// Takes the reminder of `commandID` off this device and stops its alarm here. One still
    /// waiting for Trio is cancelled: it never starts. One Trio confirmed is hidden: it no longer
    /// shows on this device, and the others go on showing it. One without a record yet (the watch
    /// cancelled it before its record or reply arrived) is kept ended.
    static func dismiss(commandID: String) async {
        await queue.run {
            if let found = MealReminderStore.load().first(where: { $0.commandID == commandID }) {
                stop(found)
            }
            var records = MealReminderStore.load()
            let now = Date()
            if let index = records.firstIndex(where: { $0.commandID == commandID }) {
                if records[index].confirmedAt == nil {
                    records[index].endedAt = now
                } else if records[index].hiddenAt == nil {
                    records[index].hiddenAt = now
                    records[index].alarmOn = false
                }
            } else {
                records.append(.cancelled(commandID: commandID, at: now))
            }
            MealReminderStore.save(records)
        }
    }

    /// Turns this device's own alarm for the reminder on or off. The reminder shows either way.
    /// Not for one that ended or was hidden here.
    static func setAlarm(commandID: String, on: Bool) async {
        await queue.run {
            let found = MealReminderStore.load().first { $0.commandID == commandID }
            guard var record = found, record.endedAt == nil, record.hiddenAt == nil else { return }
            stop(record)
            if on, let fireDate = record.fireDate, fireDate.timeIntervalSinceNow >= 1 {
                record.ringsAsAlarm = await schedule(record, fireDate: fireDate, onBGCard: MealCountdown.onBGCard, anew: true)
            }
            var records = MealReminderStore.load()
            guard let index = records.firstIndex(where: { $0.commandID == commandID }),
                  records[index].endedAt == nil, records[index].hiddenAt == nil
            else {
                // Ended or hidden while its alarm was being set.
                stop(record)
                return
            }
            records[index].alarmOn = on
            records[index].ringsAsAlarm = record.ringsAsAlarm
            MealReminderStore.save(records)
        }
    }

    /// Takes LF Hub's list of the reminders the patient's devices set: those other devices set
    /// show here from now on, and one withdrawn before its time ends here too, with its alarm.
    static func take(shared: [SharedMeal]) async {
        await queue.run {
            let now = Date()
            var preview = MealReminderStore.load()
            for record in MealReminderSharing.merge(shared, into: &preview, now: now) {
                stop(record)
            }
            var records = MealReminderStore.load()
            let before = records
            _ = MealReminderSharing.merge(shared, into: &records, now: now)
            if records != before { MealReminderStore.save(records) }
        }
    }

    /// LF Hub's list is no longer followed: the reminders other devices set go from this device,
    /// with any alarm turned on for them. They are forgotten, not ended, so a BG widget that
    /// still gets one from the hub goes on showing it; one hidden or answered here is kept, and
    /// stays off this device.
    static func forgetShared() async {
        await queue.run {
            for record in MealReminderStore.load() where forgets(record) && record.endedAt == nil {
                stop(record)
            }
            var records = MealReminderStore.load()
            let before = records.count
            records.removeAll(where: forgets)
            if records.count != before { MealReminderStore.save(records) }
        }
    }

    private static func forgets(_ record: MealReminderRecord) -> Bool {
        record.setBy != nil && record.hiddenAt == nil && record.answeredAt == nil
    }

    /// LF Hub says a reminder another device set is no longer active: its alarm comes off this
    /// device and it ends here. Whether there was such a reminder.
    static func withdraw(commandID: String) async -> Bool {
        let result = FlagBox()
        await queue.run {
            let found = MealReminderStore.load().first { $0.commandID == commandID && $0.setBy != nil && $0.endedAt == nil }
            guard let found else { return }
            stop(found)
            result.value = true
            var records = MealReminderStore.load()
            // Unless the app ended it meanwhile, from the hub's list.
            guard let index = records.firstIndex(where: { $0.commandID == commandID && $0.setBy != nil && $0.endedAt == nil })
            else { return }
            records[index].endedAt = Date()
            MealReminderStore.save(records)
        }
        return result.value
    }

    private static func apply(_ reply: MealReminderReplyInfo, receivedAt: Date) async -> Outcome? {
        var records = MealReminderStore.load()
        guard let action = MealReminderReply.action(for: reply, records: records, receivedAt: receivedAt) else { return nil }
        let now = Date()
        switch action {
        case var .arm(record):
            guard let fireDate = record.fireDate, fireDate.timeIntervalSince(now) >= 1 else {
                record.endedAt = now
                MealReminderStore.upsert(record, into: &records)
                MealReminderStore.save(records)
                return Outcome(log: "\(record.minutes) min reminder for the \(record.commandType) not started: the reply came too late", note: nil)
            }
            // One reminder a device set counts down at a time: its newer meal replaces its older one,
            // for every device. Those other devices set are theirs to replace.
            var replaced: Set<String> = []
            for index in records.indices where records[index].commandID != record.commandID
                && records[index].setBy == nil
                && records[index].ringsOnWatch == record.ringsOnWatch && records[index].isCountingDown(at: now)
            {
                stop(records[index])
                records[index].endedAt = now
                replaced.insert(records[index].commandID)
            }
            if record.ringsOnWatch {
                // The watch that sent the command rings it; this iPhone only shows the countdown.
                MealReminderStore.upsert(record, into: &records)
                MealReminderStore.save(records)
                return Outcome(
                    log: "\(record.minutes) min reminder for the \(record.commandType) started, rings on the watch at \(fireDate)",
                    note: "Meal reminder at \(timeText(fireDate))."
                )
            }
            let onBGCard = MealCountdown.onBGCard
            let ringsAsAlarm = await schedule(record, fireDate: fireDate, onBGCard: onBGCard)
            record.ringsAsAlarm = ringsAsAlarm
            // Setting the alarm takes a moment, in which the app may have written, as with LF Hub's
            // list of the other devices' reminders: the changes go onto the reminders as stored now.
            var stored = MealReminderStore.load()
            for index in stored.indices where replaced.contains(stored[index].commandID) && stored[index].endedAt == nil {
                stored[index].endedAt = now
            }
            if let index = stored.firstIndex(where: { $0.commandID == record.commandID }) {
                guard stored[index].endedAt == nil else {
                    // Cancelled while its alarm was being set.
                    stop(record)
                    MealReminderStore.save(stored)
                    return Outcome(log: "\(record.minutes) min reminder for the \(record.commandType) not started: it was cancelled meanwhile", note: nil)
                }
                stored[index].confirmedAt = record.confirmedAt
                stored[index].ringsAsAlarm = ringsAsAlarm
            } else {
                stored.append(record)
            }
            MealReminderStore.save(stored)
            let rings = !ringsAsAlarm ? "a notification"
                : onBGCard ? "an alarm, counting down on the BG card" : "an alarm with its own countdown card"
            return Outcome(
                log: "\(record.minutes) min reminder for the \(record.commandType) started, rings as \(rings) at \(fireDate)",
                note: "Meal reminder at \(timeText(fireDate))."
            )
        case let .cancel(record, reason):
            let wasCounting = record.confirmedAt != nil
            if wasCounting { stop(record) }
            var ended = record
            ended.endedAt = now
            MealReminderStore.upsert(ended, into: &records)
            MealReminderStore.save(records)
            return Outcome(
                log: "reminder for the \(record.commandType) \(wasCounting ? "cancelled" : "not started"): \(reason)",
                note: wasCounting ? "Meal reminder cancelled." : "Meal reminder not set."
            )
        }
    }

    /// Rings `record` at `fireDate`, as an alarm when AlarmKit allows it. Whether it rings as one.
    /// `onBGCard`: the BG card counts it down, so the alarm has no countdown card of its own.
    /// `anew`: the alarm was just taken off and is set again, so one the system may still list
    /// is not taken for set.
    private static func schedule(_ record: MealReminderRecord, fireDate: Date, onBGCard: Bool, anew: Bool = false) async -> Bool {
        let duration = max(fireDate.timeIntervalSinceNow, 1)
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
            if #available(iOS 26, *),
               await scheduleAlarm(record, fireDate: Date().addingTimeInterval(duration), countdownCard: !onBGCard, anew: anew)
            {
                return true
            }
        #endif
        await scheduleNotification(record, duration: duration)
        return false
    }

    /// The reminder's alarm was stopped on this iPhone: it no longer reads Time to eat.
    static func answered(commandID: String) async {
        await queue.run {
            var records = MealReminderStore.load()
            guard let index = records.firstIndex(where: { $0.commandID == commandID }),
                  records[index].answeredAt == nil
            else { return }
            records[index].answeredAt = Date()
            MealReminderStore.save(records)
        }
    }

    /// Stops the reminder's alarm, or removes the notification standing in for it.
    static func stop(_ record: MealReminderRecord) {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
            if #available(iOS 26, *), let alarmID = MealReminder.alarmID(forCommandID: record.commandID) {
                // A counting-down alarm is cancelled; one that already rings is stopped.
                try? AlarmKit.AlarmManager.shared.cancel(id: alarmID)
                try? AlarmKit.AlarmManager.shared.stop(id: alarmID)
            }
        #endif
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [record.notificationID])
    }

    private static func scheduleNotification(_ record: MealReminderRecord, duration: TimeInterval) async {
        let content = UNMutableNotificationContent()
        content.title = "Time to eat"
        content.body = record.summary.isEmpty ? "Meal reminder" : "Meal reminder: \(record.summary)"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: duration, repeats: false)
        let request = UNNotificationRequest(identifier: record.notificationID, content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(request)
    }

    private static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        /// `countdownCard`: AlarmKit's countdown timer, with its own card. Without it a plain
        /// alarm at `fireDate`, which shows nothing until it rings.
        @available(iOS 26, *)
        private static func scheduleAlarm(_ record: MealReminderRecord, fireDate: Date, countdownCard: Bool, anew: Bool) async -> Bool {
            // An extension can read notDetermined after the app was allowed, so only a
            // denial skips the attempt.
            guard AlarmKit.AlarmManager.shared.authorizationState != .denied,
                  let alarmID = MealReminder.alarmID(forCommandID: record.commandID)
            else { return false }
            // Another handler of the same reply set it already.
            if !anew, ((try? AlarmKit.AlarmManager.shared.alarms) ?? []).contains(where: { $0.id == alarmID }) { return true }
            let metadata = MealReminderMetadata(carbs: record.carbs, bolus: record.bolus)
            let answer = AnswerMealReminderIntent(commandID: record.commandID)
            let configuration: AlarmKit.AlarmManager.AlarmConfiguration<MealReminderMetadata>
            if countdownCard {
                let attributes = AlarmAttributes<MealReminderMetadata>(
                    presentation: AlarmPresentation(
                        alert: alert(),
                        countdown: AlarmPresentation.Countdown(title: "Time to eat in")
                    ),
                    metadata: metadata,
                    tintColor: .orange
                )
                configuration = .timer(
                    duration: max(fireDate.timeIntervalSinceNow, 1),
                    attributes: attributes,
                    stopIntent: answer,
                    sound: .default
                )
            } else {
                let attributes = AlarmAttributes<MealReminderMetadata>(
                    presentation: AlarmPresentation(alert: alert()),
                    metadata: metadata,
                    tintColor: .orange
                )
                configuration = .alarm(
                    schedule: .fixed(fireDate),
                    attributes: attributes,
                    stopIntent: answer,
                    sound: .default
                )
            }
            do {
                _ = try await AlarmKit.AlarmManager.shared.schedule(id: alarmID, configuration: configuration)
                return true
            } catch {
                return false
            }
        }

        /// iOS 26.0 needs a stop button on the alert; from 26.1 the system provides it.
        @available(iOS 26, *)
        private static func alert() -> AlarmPresentation.Alert {
            if #available(iOS 26.1, *) {
                return AlarmPresentation.Alert(title: "Time to eat")
            }
            return AlarmPresentation.Alert(
                title: "Time to eat",
                stopButton: AlarmButton(text: "OK", textColor: .white, systemImageName: "fork.knife")
            )
        }
    #endif

    /// Runs the replies one at a time within this process, so the two replies to a bolus
    /// never both start its reminder and a failure right behind a success is not undone.
    private static let queue = ReplyQueue()

    private final class ReplyQueue: @unchecked Sendable {
        private let lock = NSLock()
        private var tail: Task<Void, Never>?

        func run(_ work: @escaping @Sendable () async -> Void) async {
            let task: Task<Void, Never> = lock.withLock {
                let previous = tail
                let next = Task {
                    await previous?.value
                    await work()
                }
                tail = next
                return next
            }
            await task.value
        }
    }

    private final class OutcomeBox: @unchecked Sendable {
        var outcome: Outcome?
    }

    private final class FlagBox: @unchecked Sendable {
        var value = false
    }
}

#if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    /// Runs in the app when the meal reminder's alarm is stopped, and marks the reminder
    /// answered, so the BG card, Home and the bar above the tabs stop reading Time to eat.
    @available(iOS 26, *)
    struct AnswerMealReminderIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Answer Meal Reminder"
        static let isDiscoverable = false

        @Parameter(title: "Command ID") var commandID: String

        init() {}

        init(commandID: String) {
            self.commandID = commandID
        }

        func perform() async throws -> some IntentResult {
            await MealReminderAlarm.answered(commandID: commandID)
            // LF Hub's own card for this device stops reading Time to eat too, also with the app not on screen.
            _ = await MealReminderHubReport.send()
            return .result()
        }
    }
#endif
