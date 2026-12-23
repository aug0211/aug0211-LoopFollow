// LoopFollow
// WatchMealReminders.swift

import SwiftUI
import UserNotifications
import WatchConnectivity

/// The watch app's side of the meal reminders the watch rings: records the reminder a
/// command is sent with and sets its alarm, publishes it for the Remote screen, and cancels it
/// on the watch and the iPhone. The notification service extension starts it from Trio's
/// reply; both keep the reminders in `MealReminderStore`.
@MainActor
final class WatchMealReminders: ObservableObject {
    static let shared = WatchMealReminders()

    /// The reminder counting down, if any.
    @Published private(set) var active: MealReminderRecord?
    /// The newest reminder waiting for Trio to confirm its command, if any.
    @Published private(set) var waiting: MealReminderRecord?
    /// The command whose reminder the watch alarm is set for, if any.
    @Published private(set) var alarmCommandID: String?
    /// Why the newest reminder's watch alarm could not be set.
    @Published private(set) var alarmProblem: String?
    /// Whether the watch alarm taps now, until stopped.
    @Published private(set) var alarmRinging = false
    /// The reminder whose watch alarm rang, until acknowledged or for a while.
    @Published private(set) var rang: MealReminderRecord?
    /// What the reminder's alerts, the backup to the alarm, can do under a Focus.
    @Published private(set) var backupAlerts: BackupAlerts?

    enum BackupAlerts: Equatable {
        case notAllowed
        case breakThroughFocus
        case mayBeSilenced
    }

    /// Replies still in Notification Center this recent are read again when the app opens.
    private static let replyLookback: TimeInterval = 75 * 60
    /// The Remote screen says the alarm rang for this long, unless acknowledged.
    private static let rangLimit: TimeInterval = 15 * 60

    private var refreshTimer: Timer?
    private var rangAt: Date?

    private init() {
        refresh()
    }

    /// Records the reminder a command is being sent with, and sets its alarm while the app is
    /// active, as watchOS requires.
    func register(commandID: String, commandType: String, minutes: Int, carbs: Double, bolus: Double, sentAt: Date) {
        let record = MealReminderRecord(commandID: commandID, commandType: commandType, minutes: minutes,
                                        carbs: carbs, bolus: bolus, sentAt: sentAt)
        WatchMealReminderAlarm.shared.schedule(commandID: commandID,
                                               fireDate: sentAt.addingTimeInterval(TimeInterval(minutes * 60)))
        Task {
            await WatchMealReminderAlerts.register(record)
            refresh()
        }
    }

    /// Cancels the reminder on the watch and takes it off its iPhone, which shows it too. One Trio
    /// confirmed goes on showing on the patient's other devices, through LF Hub: each device
    /// controls only itself.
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

    /// The watch alarm rang for the reminder of `commandID`, which it ended: the Remote screen
    /// says so, for when the app is opened from the alarm.
    func alarmRang(commandID: String) {
        rang = MealReminderStore.load().first { $0.commandID == commandID }
        rangAt = Date()
        refresh()
    }

    func acknowledgeRang() {
        rang = nil
        rangAt = nil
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

    /// Publishes the reminders the watch rings, and withdraws the alarm of one that ended.
    /// Refreshes again when one ends, and every few seconds while one waits for Trio, whose
    /// reply the extension applies.
    func refresh() {
        let now = Date()
        let records = MealReminderStore.load(now: now).filter(\.ringsOnWatch)
        let counting = records
            .filter { $0.isCountingDown(at: now) }
            .max { ($0.confirmedAt ?? .distantPast) < ($1.confirmedAt ?? .distantPast) }
        let newestWaiting = records.filter(\.isWaiting).max { $0.sentAt < $1.sentAt }
        if active != counting { active = counting }
        if waiting != newestWaiting { waiting = newestWaiting }

        let alarm = WatchMealReminderAlarm.shared
        alarm.sync()
        let alarmID = alarm.commandID()
        if alarmCommandID != alarmID { alarmCommandID = alarmID }
        if alarmProblem != alarm.problem { alarmProblem = alarm.problem }
        if alarmRinging != alarm.isRinging { alarmRinging = alarm.isRinging }
        if counting != nil || newestWaiting != nil { readBackupAlerts() }
        if let rangAt, now.timeIntervalSince(rangAt) >= Self.rangLimit { acknowledgeRang() }

        refreshTimer?.invalidate()
        refreshTimer = nil
        var ends: [Date?] = [counting?.fireDate, newestWaiting.map { $0.sentAt.addingTimeInterval(MealReminderStore.waitLimit) }]
        if newestWaiting != nil { ends.append(now.addingTimeInterval(5)) }
        if let rangAt { ends.append(rangAt.addingTimeInterval(Self.rangLimit)) }
        if let next = ends.compactMap({ $0 }).min() {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: max(next.timeIntervalSinceNow, 0) + 1, repeats: false) { _ in
                Task { @MainActor in WatchMealReminders.shared.refresh() }
            }
        }
    }

    /// The watch's profiles have no Time Sensitive entitlement, so this reads whether watchOS
    /// lets the alerts through a Focus anyway.
    private func readBackupAlerts() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let state: BackupAlerts
            switch settings.authorizationStatus {
            case .denied, .notDetermined:
                state = .notAllowed
            default:
                state = settings.timeSensitiveSetting == .enabled ? .breakThroughFocus : .mayBeSilenced
            }
            if backupAlerts != state { backupAlerts = state }
        }
    }
}

/// The meal reminder the watch rings, on the Remote screen: its countdown once Trio confirmed
/// the command, or that it waits for Trio, with Cancel, and whether its alarm is set. Stop while
/// its alarm taps, and that it rang after. Nothing when there is none.
struct WatchMealReminderRow: View {
    @ObservedObject private var reminders = WatchMealReminders.shared

    var body: some View {
        if reminders.alarmRinging {
            row(title: "Time to eat", tint: .orange, detail: reminders.rang?.summary ?? "", status: [],
                button: "Stop Alarm", role: nil, action: { WatchMealReminderAlarm.shared.stop() },
                countdown: { EmptyView() })
        } else if let active = reminders.active, let fireDate = active.fireDate {
            row(title: "Time to eat in", tint: .orange, detail: active.summary, status: status(for: active),
                button: "Cancel Reminder", role: .destructive, action: { reminders.cancel(active) }) {
                Text(timerInterval: Date() ... max(Date(), fireDate), countsDown: true)
                    .font(Font.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
            }
        } else if let waiting = reminders.waiting {
            row(
                title: "Eat reminder: \(waiting.minutes) min",
                tint: .secondary,
                detail: "Starts when Trio confirms the \(waiting.commandType).",
                status: status(for: waiting),
                button: "Cancel Reminder",
                role: .destructive,
                action: { reminders.cancel(waiting) },
                countdown: { EmptyView() }
            )
        } else if let rang = reminders.rang {
            row(title: "Time to eat", tint: .orange, detail: rang.summary, status: [],
                button: "OK", role: nil, action: { reminders.acknowledgeRang() },
                countdown: { EmptyView() })
        }
    }

    /// Whether the reminder's alarm is set, and what its backup alerts can do under a Focus.
    private func status(for record: MealReminderRecord) -> [String] {
        var lines: [String] = []
        if reminders.alarmCommandID == record.commandID {
            lines.append("Watch alarm set.")
        } else if reminders.alarmCommandID != nil {
            lines.append("Watch alarm set for another reminder.")
        } else if let problem = reminders.alarmProblem {
            lines.append("Watch alarm off: \(problem)")
        } else {
            lines.append("Watch alarm off.")
        }
        switch reminders.backupAlerts {
        case .breakThroughFocus?:
            lines.append("Backup alerts break through a Focus.")
        case .mayBeSilenced?:
            lines.append("Backup alerts may be silenced by a Focus.")
        case .notAllowed?:
            lines.append("Backup alerts off: LoopFollow's notifications aren't allowed.")
        case nil:
            break
        }
        return lines
    }

    private func row<Countdown: View>(
        title: String,
        tint: Color,
        detail: String,
        status: [String],
        button: String,
        role: ButtonRole?,
        action: @escaping () -> Void,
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
            ForEach(status, id: \.self) { line in
                Text(line)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(role: role, action: action) {
                Text(button)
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
