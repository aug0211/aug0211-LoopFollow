// LoopFollow
// WatchMealReminderAlarm.swift

import Foundation
import WatchKit

/// Rings the meal reminders the watch sends as a watch alarm: a smart alarm session, set when
/// the command is sent. It rings even when Trio's reply never reaches the watch, and watchOS
/// shows it as an alarm with Stop, not as a notification that a Focus can silence. It taps when
/// the reminder is due and a minute and two minutes later, then softly every minute until it is
/// stopped: watchOS repeats an alarm's taps until then, for up to half an hour. Opening the app
/// stops it too. The reminder's alerts stay as a backup and are removed when the alarm rings.
///
/// watchOS lets the app set or withdraw an alarm only while the app is active, and gives it no
/// hold on an alarm set before the app last closed. So an alarm whose reminder ended while it
/// could not be withdrawn (cancelled on the iPhone, Trio reported a failure, or the app closed
/// in between) still comes on at its time, tapping softly until stopped.
@MainActor
final class WatchMealReminderAlarm: NSObject, WKExtendedRuntimeSessionDelegate {
    static let shared = WatchMealReminderAlarm()

    /// The session starts this long before the reminder is due.
    private static let lead: TimeInterval = 30
    /// The alarm rings this much early, so that it removes the reminder's first alert in time.
    private static let earlyBy: TimeInterval = 2
    /// A session that starts this close to the plan's start is the plan's alarm.
    private static let startTolerance: TimeInterval = 180
    /// After a tap over the open app, the app ends the alarm this much later.
    private static let tapGrace: UInt64 = 2_000_000_000

    private static let planKey = "mealReminderAlarmPlan"
    private static let problemKey = "mealReminderAlarmProblem"

    /// The alarm set in this launch of the app, until it starts.
    private var scheduled: (session: WKExtendedRuntimeSession, commandID: String)?
    /// The plan's alarm once it started, until it ends.
    private var running: (session: WKExtendedRuntimeSession, commandID: String)?
    /// Other alarms that may still start or run: replaced ones, and ones set before the app
    /// last closed. Kept so their delegate calls arrive.
    private var others: [WKExtendedRuntimeSession] = []
    /// The sessions that tap, which every alarm must before it ends.
    private var tapping: Set<ObjectIdentifier> = []
    private var hasRung = false
    private var ringTask: Task<Void, Never>?

    /// Whether the plan's alarm taps now, until stopped.
    private(set) var isRinging = false

    /// Why the newest reminder's alarm could not be set; nil once one is set.
    var problem: String? {
        UserDefaults.standard.string(forKey: Self.problemKey)
    }

    /// The command whose reminder the alarm is set for, if any.
    func commandID() -> String? {
        livePlan()?.commandID
    }

    // MARK: - From the app

    /// Sets the alarm for a reminder being sent, which happens with the app active. watchOS
    /// keeps one alarm set at a time, so a newer reminder takes it from an older one.
    func schedule(commandID: String, fireDate: Date) {
        guard WKApplication.shared().applicationState == .active else {
            setProblem("The watch app wasn't active when the reminder was set.")
            return
        }
        Self.clearPlan()
        withdrawStale()
        if let old = scheduled?.session { keep(old) }
        let startDate = max(fireDate.addingTimeInterval(-Self.lead), Date())
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        scheduled = (session, commandID)
        Self.savePlan(WatchMealReminderAlarmPlan(commandID: commandID, fireDate: fireDate, startDate: startDate))
        setProblem(nil)
        session.start(at: startDate)
    }

    /// Withdraws the alarms that no longer ring for a reminder, after the reminders changed.
    func sync() {
        withdrawStale()
    }

    /// The app became active: opening it answers an alarm that rang, and it can withdraw the
    /// alarms that no longer ring for a reminder.
    func appBecameActive() {
        withdrawStale()
    }

    /// Stops the alarm from the app.
    func stop() {
        guard let running, WKApplication.shared().applicationState == .active else { return }
        running.session.invalidate()
    }

    /// watchOS relaunched the app to run an alarm set before the app closed.
    func resume(_ session: WKExtendedRuntimeSession) {
        session.delegate = self
        if session.state == .running {
            keep(session)
            started(session)
        } else if scheduled == nil, let plan = livePlan() {
            // Taken for the plan's alarm until it starts, when its start time tells for sure.
            scheduled = (session, plan.commandID)
        } else {
            keep(session)
        }
    }

    // MARK: - Delegate

    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        Task { @MainActor in self.started(extendedRuntimeSession) }
    }

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        Task { @MainActor in self.willExpire(extendedRuntimeSession) }
    }

    nonisolated func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: Error?
    ) {
        let code = (error as NSError?)?.code
        Task { @MainActor in self.invalidated(extendedRuntimeSession, reason: reason, errorCode: code) }
    }

    // MARK: - Running

    private func started(_ session: WKExtendedRuntimeSession) {
        guard session !== running?.session else { return }
        if session === scheduled?.session { scheduled = nil }
        // watchOS keeps nothing on a session to tell which reminder it is for, so the plan's
        // alarm is the one that starts when the plan's did.
        if let plan = livePlan(), running?.commandID != plan.commandID,
           abs(Date().timeIntervalSince(plan.startDate)) < Self.startTolerance
        {
            others.removeAll { $0 === session }
            if let old = running?.session { keep(old) }
            run(session, plan: plan)
        } else if !tapping.contains(ObjectIdentifier(session)) {
            // Left over from a reminder that was replaced or ended: soft taps, which watchOS
            // asks of every alarm, and the reminder's alerts stand.
            keep(session)
            tap(session, loud: false)
            withdrawSoon()
        }
    }

    private func run(_ session: WKExtendedRuntimeSession, plan: WatchMealReminderAlarmPlan) {
        running = (session, plan.commandID)
        hasRung = false
        setProblem(nil)
        ringTask?.cancel()
        ringTask = Task {
            // Looks again every few seconds, for Trio's reply moving the time.
            while !Task.isCancelled {
                let wait = self.ringDate(session, plan: plan).timeIntervalSinceNow - Self.earlyBy
                if wait <= 0 { break }
                try? await Task.sleep(nanoseconds: UInt64(min(wait, 10) * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            self.ring(session, plan: plan)
        }
    }

    /// When the reminder is due once Trio confirmed the command; otherwise as planned at
    /// sending, so a reply that never reached the watch does not leave it silent. Before the
    /// session ends, since an alarm must tap before then.
    private func ringDate(_ session: WKExtendedRuntimeSession, plan: WatchMealReminderAlarmPlan) -> Date {
        let record = MealReminderStore.load().first { $0.commandID == plan.commandID }
        var date = record?.fireDate ?? plan.fireDate
        if let expiration = session.expirationDate {
            date = min(date, expiration.addingTimeInterval(-120))
        }
        return date
    }

    private func ring(_ session: WKExtendedRuntimeSession, plan: WatchMealReminderAlarmPlan) {
        ringTask = nil
        guard session === running?.session, session.state == .running, !hasRung else { return }
        hasRung = true
        guard livePlan()?.commandID == plan.commandID else {
            // Its reminder ended while the alarm could not be withdrawn.
            tap(session, loud: false)
            withdrawSoon()
            return
        }
        if WKApplication.shared().applicationState == .active {
            // watchOS shows no alarm over the open app, which has to end it itself: one tap,
            // and the reminder's alerts show in the app instead.
            tap(session, loud: true)
            withdrawSoon()
            return
        }
        isRinging = true
        tap(session, loud: true)
        // The alarm stands in for the reminder's alerts, and the reminder is done.
        Task {
            await WatchMealReminderAlerts.cancel(commandID: plan.commandID)
            WatchMealReminders.shared.alarmRang(commandID: plan.commandID)
        }
    }

    /// Taps until the alarm ends, as watchOS has every alarm do: a loud alarm taps strongly when
    /// due and a minute and two minutes later, as the reminder's alerts would, and softly after.
    private func tap(_ session: WKExtendedRuntimeSession, loud: Bool) {
        tapping.insert(ObjectIdentifier(session))
        session.notifyUser(hapticType: loud ? .notification : .click, repeatHandler: alarmTaps(loud: loud))
    }

    /// A session must tap before it ends: one that has not taps now.
    private func willExpire(_ session: WKExtendedRuntimeSession) {
        guard session.state == .running, !tapping.contains(ObjectIdentifier(session)) else { return }
        tap(session, loud: false)
    }

    /// Withdraws the alarms that no longer ring for a reminder once a tap played: soon if the
    /// app is active then, otherwise when it is next.
    private func withdrawSoon() {
        Task {
            try? await Task.sleep(nanoseconds: Self.tapGrace)
            self.withdrawStale()
        }
    }

    /// Withdraws what watchOS allows of the alarms that no longer ring for a reminder: those
    /// left over, one whose reminder ended, and one that rang, which opening the app answers.
    private func withdrawStale() {
        others.removeAll { $0.state == .invalid }
        guard WKApplication.shared().applicationState == .active else { return }
        let liveID = livePlan()?.commandID
        var stale = others
        if let scheduled, scheduled.commandID != liveID { stale.append(scheduled.session) }
        if let running, running.commandID != liveID || hasRung { stale.append(running.session) }
        for session in stale where session.state == .scheduled || session.state == .running {
            // An alarm that started must tap before it ends, also one ended early.
            if session.state == .running, !tapping.contains(ObjectIdentifier(session)) {
                tap(session, loud: false)
            }
            session.invalidate()
        }
    }

    private func invalidated(
        _ session: WKExtendedRuntimeSession,
        reason: WKExtendedRuntimeSessionInvalidationReason,
        errorCode: Int?
    ) {
        tapping.remove(ObjectIdentifier(session))
        others.removeAll { $0 === session }
        if let scheduled, scheduled.session === session {
            self.scheduled = nil
            // It ended before it started, other than by being withdrawn.
            if Self.loadPlan()?.commandID == scheduled.commandID {
                Self.clearPlan()
                setProblem(Self.problemText(reason: reason, errorCode: errorCode))
            }
        }
        if let running, running.session === session {
            self.running = nil
            ringTask?.cancel()
            ringTask = nil
            hasRung = false
            isRinging = false
            if Self.loadPlan()?.commandID == running.commandID { Self.clearPlan() }
        }
        WatchMealReminders.shared.refresh()
    }

    private func keep(_ session: WKExtendedRuntimeSession) {
        if !others.contains(where: { $0 === session }) { others.append(session) }
    }

    private static func problemText(reason: WKExtendedRuntimeSessionInvalidationReason, errorCode: Int?) -> String {
        switch reason {
        case .error:
            switch errorCode.flatMap(WKExtendedRuntimeSessionErrorCode.init(rawValue:)) {
            case .barDisabled?:
                return "Background App Refresh is off for LoopFollow. Turn it on in the watch's Settings, General, Background App Refresh."
            case .mustBeActiveToStartOrSchedule?:
                return "The watch app wasn't active when the reminder was set."
            case .notApprovedToSchedule?, .notApprovedToStartSession?:
                return "watchOS doesn't allow LoopFollow's alarm."
            default:
                return "watchOS couldn't set the alarm."
            }
        case .sessionInProgress:
            return "An earlier alarm is still set on the watch."
        case .suppressedBySystem:
            return "watchOS stopped the alarm."
        default:
            return "watchOS ended the alarm before it rang."
        }
    }

    // MARK: - Storage

    /// The plan, while its reminder has not ended and its alarm could still run.
    private func livePlan() -> WatchMealReminderAlarmPlan? {
        guard let plan = Self.loadPlan() else { return nil }
        let record = MealReminderStore.load().first { $0.commandID == plan.commandID }
        guard record?.endedAt == nil, Date().timeIntervalSince(plan.fireDate) < 31 * 60 else {
            Self.clearPlan()
            return nil
        }
        return plan
    }

    private func setProblem(_ text: String?) {
        if let text {
            UserDefaults.standard.set(text, forKey: Self.problemKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.problemKey)
        }
    }

    private static func loadPlan() -> WatchMealReminderAlarmPlan? {
        guard let data = UserDefaults.standard.data(forKey: planKey) else { return nil }
        return try? JSONDecoder().decode(WatchMealReminderAlarmPlan.self, from: data)
    }

    private static func savePlan(_ plan: WatchMealReminderAlarmPlan) {
        if let data = try? JSONEncoder().encode(plan) {
            UserDefaults.standard.set(data, forKey: planKey)
        }
    }

    private static func clearPlan() {
        UserDefaults.standard.removeObject(forKey: planKey)
    }
}

/// The reminder the alarm is set for. Kept across launches: watchOS relaunches the app to run
/// the alarm.
private struct WatchMealReminderAlarmPlan: Codable {
    let commandID: String
    /// When the reminder is due if Trio confirms the command right away.
    let fireDate: Date
    /// When the alarm's session starts.
    let startDate: Date
}

/// The taps after an alarm's first, a minute apart, the longest gap watchOS allows: for a loud
/// alarm two more strong ones, then soft ones until it is stopped.
private func alarmTaps(loud: Bool) -> (UnsafeMutablePointer<WKHapticType>) -> TimeInterval {
    let count = AlarmTapCount()
    return { next in
        next.pointee = loud && count.next() <= 2 ? .notification : .click
        return 60
    }
}

private final class AlarmTapCount: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}
