// LoopFollow
// WatchMealReminderAlerts.swift

// Used by the watch app and LoopFollowWatchNotificationService. Empty on iOS.

#if os(watchOS)
    import Foundation
    import UserNotifications

    /// The alerts of the meal reminders the watch sends, the backup to their watch alarm: when
    /// one is due and a minute and two minutes later, until one is answered or the alarm rings.
    /// The watch's notification service extension starts and cancels them from Trio's replies,
    /// which reach the watch without the iPhone; the app records them when sending and cancels them.
    enum WatchMealReminderAlerts {
        static let categoryID = "mealReminder"
        /// The command id an alert belongs to, in the alert's userInfo.
        static let commandIDKey = "mealReminderCommandID"

        /// Any answer to an alert, Dismiss included, reaches the app, which removes the rest.
        static var category: UNNotificationCategory {
            UNNotificationCategory(identifier: categoryID, actions: [], intentIdentifiers: [], options: [.customDismissAction])
        }

        /// What a reply did, for the log, and a line for the reply's own notification.
        struct Outcome: Sendable {
            let log: String
            let note: String?
        }

        /// Records the reminder a command is being sent with. When the reply already started
        /// it, only its amounts change.
        static func register(_ record: MealReminderRecord) async {
            await queue.run {
                var records = MealReminderStore.load()
                if let index = records.firstIndex(where: { $0.commandID == record.commandID }) {
                    records[index].carbs = record.carbs
                    records[index].bolus = record.bolus
                } else {
                    records.append(record)
                }
                MealReminderStore.save(records)
            }
        }

        /// Applies Trio's reply to a meal or bolus command: starts or cancels the reminder the
        /// watch rings for it. Nil when it concerns none. Replies are applied one at a time.
        static func handleReply(_ reply: MealReminderReplyInfo, receivedAt: Date) async -> Outcome? {
            let result = OutcomeBox()
            await queue.run { result.outcome = await apply(reply, receivedAt: receivedAt) }
            return result.outcome
        }

        /// Ends the reminder of `commandID` and removes its alerts. One without a record yet
        /// (the iPhone cancelled it before Trio replied) is kept ended.
        static func cancel(commandID: String) async {
            await queue.run {
                removeAlerts(forCommandID: commandID)
                var records = MealReminderStore.load()
                let now = Date()
                if let index = records.firstIndex(where: { $0.commandID == commandID }) {
                    records[index].endedAt = now
                } else {
                    records.append(.cancelled(commandID: commandID, at: now))
                }
                MealReminderStore.save(records)
            }
        }

        /// Removes the reminder's alerts still to come and those already shown.
        static func removeAlerts(forCommandID commandID: String) {
            let ids = MealReminder.watchAlertIDs(forCommandID: commandID)
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }

        private static func apply(_ reply: MealReminderReplyInfo, receivedAt: Date) async -> Outcome? {
            var records = MealReminderStore.load()
            guard let action = MealReminderReply.action(for: reply, records: records, receivedAt: receivedAt) else { return nil }
            let now = Date()
            switch action {
            case var .arm(record):
                // The iPhone rings a reminder sent without the watch's push address.
                guard record.ringsOnWatch else { return nil }
                guard let fireDate = record.fireDate, fireDate.timeIntervalSince(now) >= 1 else {
                    record.endedAt = now
                    MealReminderStore.upsert(record, into: &records)
                    MealReminderStore.save(records)
                    return Outcome(log: "\(record.minutes) min reminder for the \(record.commandType) not started: the reply came too late", note: nil)
                }
                // One reminder counts down at a time: a newer meal replaces an older one.
                for index in records.indices where records[index].commandID != record.commandID && records[index].isCountingDown(at: now) {
                    removeAlerts(forCommandID: records[index].commandID)
                    records[index].endedAt = now
                }
                await scheduleAlerts(record, fireDate: fireDate)
                MealReminderStore.upsert(record, into: &records)
                MealReminderStore.save(records)
                return Outcome(
                    log: "\(record.minutes) min reminder for the \(record.commandType) started, alerts at \(fireDate)",
                    note: "Meal reminder at \(timeText(fireDate))."
                )
            case let .cancel(record, reason):
                guard record.ringsOnWatch else { return nil }
                let wasCounting = record.confirmedAt != nil
                removeAlerts(forCommandID: record.commandID)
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

        private static func scheduleAlerts(_ record: MealReminderRecord, fireDate: Date) async {
            let center = UNUserNotificationCenter.current()
            let ids = MealReminder.watchAlertIDs(forCommandID: record.commandID)
            for (id, offset) in zip(ids, MealReminder.watchAlertOffsets) {
                let content = UNMutableNotificationContent()
                content.title = "Time to eat"
                content.body = record.summary.isEmpty ? "Meal reminder" : "Meal reminder: \(record.summary)"
                content.sound = .default
                // The watch's profiles offer no Time Sensitive entitlement, so a Focus that
                // silences LoopFollow may silence this too.
                content.interruptionLevel = .timeSensitive
                content.categoryIdentifier = categoryID
                content.threadIdentifier = record.notificationID
                content.userInfo = [commandIDKey: record.commandID]
                let trigger = UNTimeIntervalNotificationTrigger(
                    timeInterval: max(fireDate.addingTimeInterval(offset).timeIntervalSinceNow, 1), repeats: false
                )
                try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            }
        }

        private static func timeText(_ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            return formatter.string(from: date)
        }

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
#endif
