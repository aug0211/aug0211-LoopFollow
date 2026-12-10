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
    import struct SwiftUI.Color
#endif

/// Rings the meal reminder: an AlarmKit countdown timer (iOS 26+, when allowed), which
/// rings through silent mode and Focus, shows its countdown on the Lock Screen and in the
/// Dynamic Island, and alerts on a paired Apple Watch too. Otherwise a notification. A
/// reminder the watch sent is only recorded here: the watch rings it.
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

    /// Cancels the reminder of `commandID`: stops its alarm and ends it. One without a record
    /// yet (the watch cancelled it before its record or reply arrived) is kept ended.
    static func cancel(commandID: String) async {
        await queue.run {
            var records = MealReminderStore.load()
            let now = Date()
            if let index = records.firstIndex(where: { $0.commandID == commandID }) {
                stop(records[index])
                records[index].endedAt = now
            } else {
                records.append(.cancelled(commandID: commandID, at: now))
            }
            MealReminderStore.save(records)
        }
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
            // One reminder counts down at a time on each device: a newer meal replaces an older one.
            for index in records.indices where records[index].commandID != record.commandID
                && records[index].ringsOnWatch == record.ringsOnWatch && records[index].isCountingDown(at: now)
            {
                stop(records[index])
                records[index].endedAt = now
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
            let ringsAsAlarm = await schedule(record, fireDate: fireDate)
            record.ringsAsAlarm = ringsAsAlarm
            MealReminderStore.upsert(record, into: &records)
            MealReminderStore.save(records)
            return Outcome(
                log: "\(record.minutes) min reminder for the \(record.commandType) started, rings as \(ringsAsAlarm ? "an alarm" : "a notification") at \(fireDate)",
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
    private static func schedule(_ record: MealReminderRecord, fireDate: Date) async -> Bool {
        let duration = max(fireDate.timeIntervalSinceNow, 1)
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
            if #available(iOS 26, *), await scheduleAlarm(record, duration: duration) { return true }
        #endif
        await scheduleNotification(record, duration: duration)
        return false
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
        @available(iOS 26, *)
        private static func scheduleAlarm(_ record: MealReminderRecord, duration: TimeInterval) async -> Bool {
            // An extension can read notDetermined after the app was allowed, so only a
            // denial skips the attempt.
            guard AlarmKit.AlarmManager.shared.authorizationState != .denied,
                  let alarmID = MealReminder.alarmID(forCommandID: record.commandID)
            else { return false }
            // Another handler of the same reply set it already.
            if ((try? AlarmKit.AlarmManager.shared.alarms) ?? []).contains(where: { $0.id == alarmID }) { return true }
            let attributes = AlarmAttributes<MealReminderMetadata>(
                presentation: AlarmPresentation(
                    alert: alert(),
                    countdown: AlarmPresentation.Countdown(title: "Time to eat in")
                ),
                metadata: MealReminderMetadata(carbs: record.carbs, bolus: record.bolus),
                tintColor: .orange
            )
            let configuration = AlarmKit.AlarmManager.AlarmConfiguration.timer(
                duration: duration,
                attributes: attributes,
                sound: .default
            )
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
}
