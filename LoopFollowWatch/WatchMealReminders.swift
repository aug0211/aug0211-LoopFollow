// LoopFollow
// WatchMealReminders.swift

import SwiftUI
import UserNotifications
import WatchConnectivity

/// The watch app's side of the meal reminders the watch rings: records the reminder a
/// command is sent with, publishes it for the Remote screen, and cancels it on the watch and
/// the iPhone. The notification service extension starts it from Trio's reply; both keep the
/// reminders in `MealReminderStore`.
@MainActor
final class WatchMealReminders: ObservableObject {
    static let shared = WatchMealReminders()

    /// The reminder counting down, if any.
    @Published private(set) var active: MealReminderRecord?
    /// The newest reminder waiting for Trio to confirm its command, if any.
    @Published private(set) var waiting: MealReminderRecord?

    /// Replies still in Notification Center this recent are read again when the app opens.
    private static let replyLookback: TimeInterval = 75 * 60

    private var refreshTimer: Timer?

    private init() {
        refresh()
    }

    /// Records the reminder a command is being sent with.
    func register(commandID: String, commandType: String, minutes: Int, carbs: Double, bolus: Double, sentAt: Date) {
        let record = MealReminderRecord(commandID: commandID, commandType: commandType, minutes: minutes,
                                        carbs: carbs, bolus: bolus, sentAt: sentAt)
        Task {
            await WatchMealReminderAlerts.register(record)
            refresh()
        }
    }

    /// Cancels the reminder on the watch and on the iPhone, which shows it too.
    func cancel(_ record: MealReminderRecord) {
        if WCSession.default.activationState == .activated {
            WCSession.default.transferUserInfo(["mealReminderCancel": record.commandID])
        }
        end(commandID: record.commandID)
    }

    /// Ends a reminder on the watch only: its command was not sent, or the iPhone cancelled it.
    func end(commandID: String) {
        Task {
            await WatchMealReminderAlerts.cancel(commandID: commandID)
            refresh()
        }
    }

    /// Applies a reply from Trio that reached the app. One the extension applied already changes nothing.
    func handleReply(_ userInfo: [AnyHashable: Any], receivedAt: Date) {
        guard let reply = MealReminderReplyInfo(userInfo: userInfo) else { return }
        Task {
            _ = await WatchMealReminderAlerts.handleReply(reply, receivedAt: receivedAt)
            refresh()
        }
    }

    /// Applies the Trio replies still in Notification Center, for any the extension did not handle.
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
                _ = await WatchMealReminderAlerts.handleReply(reply, receivedAt: receivedAt)
            }
            refresh()
        }
    }

    /// Publishes the reminders the watch rings. Refreshes again when one ends, and every few
    /// seconds while one waits for Trio, whose reply the extension applies.
    func refresh() {
        let now = Date()
        let records = MealReminderStore.load(now: now).filter(\.ringsOnWatch)
        let counting = records
            .filter { $0.isCountingDown(at: now) }
            .max { ($0.confirmedAt ?? .distantPast) < ($1.confirmedAt ?? .distantPast) }
        let newestWaiting = records.filter(\.isWaiting).max { $0.sentAt < $1.sentAt }
        if active != counting { active = counting }
        if waiting != newestWaiting { waiting = newestWaiting }

        refreshTimer?.invalidate()
        refreshTimer = nil
        var ends: [Date?] = [counting?.fireDate, newestWaiting.map { $0.sentAt.addingTimeInterval(MealReminderStore.waitLimit) }]
        if newestWaiting != nil { ends.append(now.addingTimeInterval(5)) }
        if let next = ends.compactMap({ $0 }).min() {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: max(next.timeIntervalSinceNow, 0) + 1, repeats: false) { _ in
                Task { @MainActor in WatchMealReminders.shared.refresh() }
            }
        }
    }
}

/// The meal reminder the watch rings, on the Remote screen: its countdown once Trio confirmed
/// the command, or that it waits for Trio, with Cancel. Nothing when there is none.
struct WatchMealReminderRow: View {
    @ObservedObject private var reminders = WatchMealReminders.shared

    var body: some View {
        if let active = reminders.active, let fireDate = active.fireDate {
            row(title: "Time to eat in", tint: .orange, detail: active.summary, cancel: { reminders.cancel(active) }) {
                Text(timerInterval: Date() ... max(Date(), fireDate), countsDown: true)
                    .font(Font.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
            }
        } else if let waiting = reminders.waiting {
            row(
                title: "Eat reminder: \(waiting.minutes) min",
                tint: .secondary,
                detail: "Starts when Trio confirms the \(waiting.commandType).",
                cancel: { reminders.cancel(waiting) },
                countdown: { EmptyView() }
            )
        }
    }

    private func row<Countdown: View>(
        title: String,
        tint: Color,
        detail: String,
        cancel: @escaping () -> Void,
        @ViewBuilder countdown: () -> Countdown
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: "fork.knife")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint)
            countdown()
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(role: .destructive, action: cancel) {
                Text("Cancel Reminder")
                    .font(.system(size: 14, weight: .semibold))
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.15)))
        .padding(.horizontal, 4)
        .padding(.bottom, 6)
    }
}
