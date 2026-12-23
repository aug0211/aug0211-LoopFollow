// LoopFollow
// MealReminderCenter.swift

import Combine
import Foundation
import UIKit
import UserNotifications
import WidgetKit

/// The app's side of the meal reminder: records the reminder a meal or bolus is sent
/// with, applies the Trio replies that reach the app itself, and publishes the reminder
/// for the countdown on the Remote screen. The notification service extension applies
/// the replies that arrive while LoopFollow is not on screen; both keep the reminders
/// in `MealReminderStore`.
///
/// With LF Hub the reminders the patient's other devices set are kept there too, as the hub
/// lists them (`takeShared`), so they show here like this device's own. Each device controls
/// only itself: it hides or answers a reminder and turns its own alarm for it on or off, and
/// tells the hub, which leaves the reminder on the other devices.
@MainActor
final class MealReminderCenter: ObservableObject {
    static let shared = MealReminderCenter()

    /// The record of `countdown`: who set it, and whether this device rings for it.
    @Published private(set) var shown: MealReminderRecord?
    /// The newest reminder waiting for Trio to confirm its command, if any.
    @Published private(set) var waiting: MealReminderRecord?
    /// The reminder shown beside the BG (the BG card, Home's graph, the bar above the tabs),
    /// counting down or reading Time to eat.
    @Published private(set) var countdown: MealCountdown?
    /// Whether `countdown` has rung: it reads Time to eat.
    @Published private(set) var countdownDue = false
    /// The alarm switch's changes still to be done; the switch shows what was last chosen until then.
    @Published private(set) var alarmChanges = 0

    /// Replies still in Notification Center this recent are read again when the app opens.
    private static let replyLookback: TimeInterval = 75 * 60

    private var refreshTimer: Timer?
    /// The alarm switch's change in progress; the next one waits for it.
    private var alarmChange: Task<Void, Never>?
    /// What LF Hub was last told of this device's reminders (`MealReminderSharing.lists`).
    private var listsTold: NSDictionary?
    private var activeObserver: NSObjectProtocol?
    private var liveActivityObserver: AnyCancellable?
    private var hubModeObserver: AnyCancellable?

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
        // The other devices' reminders are kept in step with LF Hub's list only in Hub mode. Once
        // that mode is left, or the hub itself, they go from this device, with any alarm turned
        // on for them; back in it, they show again as the hub last listed them, until it lists
        // them anew.
        hubModeObserver = Storage.shared.backgroundRefreshType.$value
            .removeDuplicates()
            .dropFirst()
            .sink { mode in
                guard StorageReadiness.ready.value else { return }
                if mode == .hub {
                    if let listed = HubBundle.shared.stored(.meals) { MealReminderCenter.takeShared(listed) }
                } else {
                    Task {
                        await MealReminderAlarm.forgetShared()
                        await MainActor.run { MealReminderCenter.shared.refresh() }
                    }
                }
            }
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

    /// Applies a reply from Trio that reached the app, or LF Hub's word that a reminder was withdrawn.
    func handleReply(_ userInfo: [AnyHashable: Any], receivedAt: Date) {
        if handleHubPush(userInfo) { return }
        guard let reply = MealReminderReplyInfo(userInfo: userInfo) else { return }
        Task {
            if let outcome = await MealReminderAlarm.handleReply(reply, receivedAt: receivedAt) {
                LogManager.shared.log(category: .apns, message: "Meal reminder: \(outcome.log)")
            }
            refresh()
        }
    }

    /// LF Hub says a reminder another device set, which this device rings its own alarm for, is
    /// no longer active (`lfMealEnded`): the alarm comes off. On an iPhone the notification
    /// service extension does this also with LoopFollow closed; a Mac has none, so there the app
    /// does while it runs. Whether the push was this one.
    @discardableResult
    func handleHubPush(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let ended = userInfo["lfMealEnded"] as? String else { return false }
        Task {
            let found = await MealReminderAlarm.withdraw(commandID: ended)
            LogManager.shared.log(category: .apns, message: "Meal reminder withdrawn by LF Hub: \(found ? "its alarm here is off" : "none here")")
            refresh()
        }
        return true
    }

    /// Takes a reminder off this device: Cancel for one still waiting for Trio, which then never
    /// starts, and Hide for one counting down, which the other devices go on showing.
    func dismiss(_ record: MealReminderRecord) {
        // The watch that sent it rings it, and the two are one person's: it comes off there too.
        if record.ringsOnWatch, !record.isShared {
            PhoneSessionManager.shared.sendMealReminderCancel(commandID: record.commandID)
        }
        cancel(commandID: record.commandID, on: "this device")
    }

    /// OK on Time to eat: stops the alarm if it still rings and ends Time to eat on this device.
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

    /// Takes the reminder of `commandID` off this device (`MealReminderAlarm.dismiss`); `device`
    /// says where it was asked, for the log.
    func cancel(commandID: String, on device: String) {
        Task {
            await MealReminderAlarm.dismiss(commandID: commandID)
            LogManager.shared.log(category: .apns, message: "Meal reminder taken off this device, asked on \(device)")
            refresh()
        }
    }

    /// Turns this device's own alarm for a reminder on or off; it shows either way. Turning it on
    /// asks once for the system alarm, where there is one.
    func setAlarm(_ on: Bool, for record: MealReminderRecord) {
        // One change at a time, in the order asked: turning it on may wait for the permission prompt.
        let previous = alarmChange
        alarmChanges += 1
        alarmChange = Task {
            await previous?.value
            if on, MealReminderAlarmPermission.current == .notAsked {
                _ = await MealReminderAlarmPermission.request()
            }
            await MealReminderAlarm.setAlarm(commandID: record.commandID, on: on)
            LogManager.shared.log(category: .apns, message: "Meal reminder: this device's alarm turned \(on ? "on" : "off")")
            refresh()
            alarmChanges -= 1
        }
    }

    /// LF Hub's list of the reminders the patient's devices set, from its bundle: those other
    /// devices set show here from now on, and one withdrawn ends here too.
    nonisolated static func takeShared(_ data: Data) {
        guard let meals = SharedMeal.list(from: data) else { return }
        Task {
            await MealReminderAlarm.take(shared: meals)
            await MainActor.run { MealReminderCenter.shared.refresh() }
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
        let newestWaiting = records.filter(\.isWaiting).max { $0.sentAt < $1.sentAt }
        if waiting != newestWaiting { waiting = newestWaiting }
        let meal = MealCountdown.current(records: records, now: now)
        let mealDue = meal?.phase(at: now) == .due
        let mealRecord = meal.flatMap { meal in records.first { $0.commandID == meal.id } }
        if shown != mealRecord { shown = mealRecord }
        if meal != countdown || mealDue != countdownDue {
            countdown = meal
            countdownDue = mealDue
            countdownChanged()
        }
        tellHub(records, now: now)

        refreshTimer?.invalidate()
        refreshTimer = nil
        let waitEnds = newestWaiting.map { $0.sentAt.addingTimeInterval(MealReminderStore.waitLimit) }
        let ends: [Date?] = [waitEnds, meal?.nextChange(after: now)]
        if let next = ends.compactMap({ $0 }).min() {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: max(next.timeIntervalSinceNow, 0) + 1, repeats: false) { _ in
                Task { @MainActor in MealReminderCenter.shared.refresh() }
            }
        }
    }

    /// LF Hub learns what this device set, hid and rings for with the client settings. They go at
    /// once, with background time: a switch turned on just before the app is left must still
    /// reach the hub, which only then tells this device when that reminder is withdrawn.
    /// HubClient's own upload follows as for any changed setting, and tries again where this failed.
    private func tellHub(_ records: [MealReminderRecord], now: Date) {
        let lists = MealReminderSharing.lists(records: records, now: now) as NSDictionary
        guard lists != listsTold else { return }
        let first = listsTold == nil
        listsTold = lists
        // The first of a launch goes with the launch's own sync.
        guard !first, HubClient.shared.isConnected else { return }
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        Task {
            let time = HubClient.BackgroundTime(name: "Meal reminder lists")
            do {
                try await HubClient.shared.uploadClientSettings()
            } catch {
                LogManager.shared.log(category: .hub, message: "Meal reminder lists not sent at once: \(error.localizedDescription)", isDebug: true)
            }
            time.end()
        }
    }

    /// The BG card shows the change at once: drawn again here while LF Hub drives it, and sent
    /// to the hub with the client settings (`MealCountdown.addClientSetting`), whose next update
    /// carries it. Without the hub the app's own update carries it.
    private func countdownChanged() {
        LogManager.shared.log(category: .apns, message: countdown.map {
            "Meal reminder on the BG card: \(countdownDue ? "Time to eat" : "due at \($0.dueAt)")"
        } ?? "Meal reminder on the BG card: none")
        #if targetEnvironment(macCatalyst)
            // The Mac's BG widget counts down what the app shows, without waiting for its next read of the hub.
            if MealCountdown.keepForMacCard(countdown) {
                MacAppGroupMirror.exportFromApp()
                WidgetCenter.shared.reloadAllTimelines()
            }
        #else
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
