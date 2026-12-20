// LoopFollow
// MealReminderCenter.swift

import Combine
import Foundation
import UIKit
import UserNotifications

/// The app's side of the meal reminder: records the reminder a meal or bolus is sent
/// with, applies the Trio replies that reach the app itself, and publishes the reminder
/// for the countdown on the Remote screen. The notification service extension applies
/// the replies that arrive while LoopFollow is not on screen; both keep the reminders
/// in `MealReminderStore`.
@MainActor
final class MealReminderCenter: ObservableObject {
    static let shared = MealReminderCenter()

    /// The reminder counting down, if any.
    @Published private(set) var active: MealReminderRecord?
    /// The newest reminder waiting for Trio to confirm its command, if any.
    @Published private(set) var waiting: MealReminderRecord?
    /// The reminder shown beside the BG (the BG card, Home's graph, the bar above the tabs),
    /// counting down or reading Time to eat.
    @Published private(set) var countdown: MealCountdown?
    /// Whether `countdown` has rung: it reads Time to eat.
    @Published private(set) var countdownDue = false

    /// Replies still in Notification Center this recent are read again when the app opens.
    private static let replyLookback: TimeInterval = 75 * 60

    private var refreshTimer: Timer?
    private var activeObserver: NSObjectProtocol?
    private var liveActivityObserver: AnyCancellable?

    private init() {
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in MealReminderCenter.shared.readDeliveredReplies() }
        }
        // The notification service extension started, cancelled or ended a reminder, or the
        // alarm's stop button answered one, while the app runs.
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in Task { @MainActor in MealReminderCenter.shared.refresh() } },
            MealReminderStore.changedNotificationName as CFString, nil, .deliverImmediately
        )
        // Whether the BG card counts reminders down, for the extension that schedules them.
        liveActivityObserver = Storage.shared.laEnabled.$value
            .sink { MealCountdown.noteLiveActivity(on: $0) }
        refresh()
    }

    /// Records the reminder a command was just sent with. When the reply already started
    /// it (a watch command's reply can arrive first), it only takes the amounts.
    func register(commandID: String, commandType: String, minutes: Int, carbs: Double, bolus: Double, sentAt: Date = Date()) {
        let record = MealReminderRecord(commandID: commandID, commandType: commandType, minutes: minutes,
                                        carbs: carbs, bolus: bolus, sentAt: sentAt)
        Task {
            await MealReminderAlarm.update { records in
                if let index = records.firstIndex(where: { $0.commandID == record.commandID }) {
                    records[index].carbs = record.carbs
                    records[index].bolus = record.bolus
                } else {
                    records.append(record)
                }
            }
            LogManager.shared.log(category: .apns, message: "Meal reminder: \(minutes) min, waiting for Trio to confirm the \(commandType)")
            refresh()
        }
    }

    /// Applies a reply from Trio that reached the app.
    func handleReply(_ userInfo: [AnyHashable: Any], receivedAt: Date) {
        guard let reply = MealReminderReplyInfo(userInfo: userInfo) else { return }
        Task {
            if let outcome = await MealReminderAlarm.handleReply(reply, receivedAt: receivedAt) {
                LogManager.shared.log(category: .apns, message: "Meal reminder: \(outcome.log)")
            }
            refresh()
        }
    }

    func cancel(_ record: MealReminderRecord) {
        // The watch that sent it rings it, so it is cancelled there too.
        if record.ringsOnWatch {
            PhoneSessionManager.shared.sendMealReminderCancel(commandID: record.commandID)
        }
        cancel(commandID: record.commandID, on: "this iPhone")
    }

    /// OK on Time to eat: stops the alarm if it still rings and ends Time to eat everywhere it shows.
    func answer(_ meal: MealCountdown) {
        Task {
            if let record = MealReminderStore.load().first(where: { $0.commandID == meal.id }) {
                MealReminderAlarm.stop(record)
            }
            await MealReminderAlarm.answered(commandID: meal.id)
            LogManager.shared.log(category: .apns, message: "Meal reminder answered in the app")
            refresh()
        }
    }

    /// Cancels the reminder of `commandID`; `device` says where, for the log.
    func cancel(commandID: String, on device: String) {
        Task {
            await MealReminderAlarm.cancel(commandID: commandID)
            LogManager.shared.log(category: .apns, message: "Meal reminder cancelled on \(device)")
            refresh()
        }
    }

    /// Applies the Trio replies still in Notification Center, for any the extension did not
    /// handle, as with a Trio that does not mark its replies for it. Applying one again does nothing.
    func readDeliveredReplies() {
        refresh()
        Task {
            let since = Date().addingTimeInterval(-Self.replyLookback)
            let replies = await UNUserNotificationCenter.current().deliveredNotifications()
                .filter { $0.date > since }
                .sorted { $0.date < $1.date }
                .compactMap { notification -> (MealReminderReplyInfo, Date)? in
                    MealReminderReplyInfo(userInfo: notification.request.content.userInfo).map { ($0, notification.date) }
                }
            guard !replies.isEmpty else { return }
            for (reply, receivedAt) in replies {
                if let outcome = await MealReminderAlarm.handleReply(reply, receivedAt: receivedAt) {
                    LogManager.shared.log(category: .apns, message: "Meal reminder, from Notification Center: \(outcome.log)")
                }
            }
            refresh()
        }
    }

    /// Publishes the stored reminders, and refreshes again when one ends.
    func refresh() {
        let now = Date()
        let records = MealReminderStore.load(now: now)
        let counting = records
            .filter { $0.isCountingDown(at: now) }
            .max { ($0.confirmedAt ?? .distantPast) < ($1.confirmedAt ?? .distantPast) }
        let newestWaiting = records.filter(\.isWaiting).max { $0.sentAt < $1.sentAt }
        if active != counting { active = counting }
        if waiting != newestWaiting { waiting = newestWaiting }
        let shown = MealCountdown.current(records: records, now: now)
        let shownDue = shown?.phase(at: now) == .due
        if shown != countdown || shownDue != countdownDue {
            countdown = shown
            countdownDue = shownDue
            countdownChanged()
        }

        refreshTimer?.invalidate()
        refreshTimer = nil
        let ends = [counting?.fireDate, newestWaiting.map { $0.sentAt.addingTimeInterval(MealReminderStore.waitLimit) },
                    shown?.nextChange(after: now)]
        if let next = ends.compactMap({ $0 }).min() {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: max(next.timeIntervalSinceNow, 0) + 1, repeats: false) { _ in
                Task { @MainActor in MealReminderCenter.shared.refresh() }
            }
        }
    }

    /// The BG card shows the change at once: drawn again here while LF Hub drives it, and sent
    /// to the hub with the client settings (`MealCountdown.addClientSetting`), whose next update
    /// carries it. Without the hub the app's own update carries it.
    private func countdownChanged() {
        LogManager.shared.log(category: .apns, message: countdown.map {
            "Meal reminder on the BG card: \(countdownDue ? "Time to eat" : "due at \($0.dueAt)")"
        } ?? "Meal reminder on the BG card: none")
        #if !targetEnvironment(macCatalyst)
            if HubClient.shared.drivesLiveActivity {
                HubLiveActivityRepair.redraw()
            } else if let snapshot = GlucoseSnapshotStore.shared.load() {
                LiveActivityManager.shared.update(snapshot: snapshot, reason: "meal reminder")
            }
        #endif
        // HubClient uploads the client settings when they differ from the last it sent.
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
    }
}
