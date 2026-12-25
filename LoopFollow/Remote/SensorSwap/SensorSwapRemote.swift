// LoopFollow
// SensorSwapRemote.swift

// Fork-only: sends swap_sensor to Trio and follows it. Trio's reply carries the two sensors after the
// command and shows at once; the devicestatus Trio uploads right after a swap then takes over, and it
// confirms the swap when the reply does not reach this device. It also keeps what that devicestatus
// says about the sensor in use, for the sensor's age and the delta. SensorChangeFollowUp.swift,
// RemoteCommandTracker.swift, SensorSwapView.swift, SAge.swift, BGData.swift and AlarmTask.swift only
// call in here.

import Combine
import Foundation
import UserNotifications

/// Sends swap_sensor and follows it: Trio's reply, or the devicestatus that shows the change.
final class SensorSwapRemote: ObservableObject {
    static let shared = SensorSwapRemote()

    /// Trio's sensors as its latest devicestatus says them; nil before one has been read.
    static let report = StorageValue<TrioSensorsReport?>(key: "trioSensorsReport", defaultValue: nil)

    /// How long a sent command waits for Trio's reply.
    static let replyTimeout: TimeInterval = 120
    /// A devicestatus older than this may no longer be true: Trio uploads one with every loop.
    static let staleAfter: TimeInterval = 15 * 60
    /// A devicestatus uploaded this long after a reply came is newer than the reply, whatever the two clocks say.
    static let clearlyNewer: TimeInterval = 120
    /// How long a devicestatus may confirm a command that got no reply. Trio acts on a command for 12
    /// minutes after it was sent, so a change later than this is not that command's.
    static let confirmWindow: TimeInterval = 15 * 60

    static let noReplyMessage = "No reply from Trio within 2 minutes. The sensors are as Trio's latest status shows."
    static let seenMessage = "Trio's status shows the change."

    /// What the last command came to.
    struct Outcome: Equatable {
        let success: Bool
        /// Trio's words, or why there is no answer from it.
        let message: String
        /// The sensors after the command; nil when nothing said.
        let sensors: SensorSwapReply.Sensors?
    }

    enum Phase: Equatable {
        case idle
        /// Sent; waiting for Trio's reply.
        case sending(target: String)
        case finished(Outcome)
    }

    /// The sensors as a reply from Trio said them, and when it came.
    struct Replied: Equatable {
        let sensors: SensorSwapReply.Sensors
        let at: Date
    }

    /// The sensors to show, and whose word they are.
    enum Shown: Equatable {
        /// Trio's reply, which no devicestatus has caught up with yet.
        case reply(SensorSwapReply.Sensors, at: Date)
        /// The latest devicestatus, uploaded at `at`.
        case status(TrioSensors, at: Date?)
    }

    typealias Sender = (_ transmitter: String, _ commandID: String, _ completion: @escaping (Bool, String?) -> Void) -> Void

    @Published private(set) var phase: Phase = .idle
    /// Trio's last reply, shown in place of the devicestatus until one says the same or is newer.
    @Published private(set) var replied: Replied?

    private let sender: Sender
    private let latestReport: () -> TrioSensorsReport?
    private let fetchStatus: () -> Void
    /// When the devicestatus is fetched after a reply that is ahead of it, in seconds after the reply.
    private let fetchDelays: [TimeInterval]

    /// The command a reply is still taken for: the last one sent.
    private var commandID: String?
    /// The transmitter that command asked for, while nothing has answered it, and until when a
    /// devicestatus may still do so.
    private var awaiting: (target: String, until: Date)?
    /// The devicestatus known at the send: only a later one says what the command did.
    private var sentWith: TrioSensorsReport?
    private var timeout: DispatchWorkItem?

    init(
        sender: @escaping Sender = { transmitter, commandID, completion in
            PushNotificationManager().sendSensorSwapPushNotification(transmitter: transmitter, commandID: commandID, completion: completion)
        },
        latestReport: @escaping () -> TrioSensorsReport? = { SensorSwapRemote.report.value },
        fetchStatus: @escaping () -> Void = { TaskScheduler.shared.rescheduleTask(id: .deviceStatus, to: Date()) },
        fetchDelays: [TimeInterval] = [3, 15, 45]
    ) {
        self.sender = sender
        self.latestReport = latestReport
        self.fetchStatus = fetchStatus
        self.fetchDelays = fetchDelays
    }

    // MARK: Availability

    /// Offered when Trio Remote Control targets a Trio whose Nightscout profile lists "swap_sensor".
    /// Whether there are sensors to swap is the devicestatus's to say.
    static func isOffered(remoteType: RemoteType, device: String, remoteCommands: [String]) -> Bool {
        TrioMealTreatment.remoteControlActive(remoteType: remoteType, device: device)
            && remoteCommands.contains(TRCCommandType.swapSensor.rawValue)
    }

    var isSending: Bool {
        if case .sending = phase { return true }
        return false
    }

    /// The sensors to show: Trio's reply while it is the newest word, else the latest devicestatus.
    /// Nil when neither names a sensor, which means the swap is not available.
    func shown(_ report: TrioSensorsReport?) -> Shown? {
        if let replied { return .reply(replied.sensors, at: replied.at) }
        guard let report, let sensors = report.sensors else { return nil }
        return .status(sensors, at: report.at)
    }

    // MARK: The sensor in use

    /// Trio's sensors as its latest devicestatus names them. Nil when another app loops, or Trio reads
    /// another CGM: the sensor's age and the delta are Nightscout's own then.
    static var trioSensors: TrioSensors? {
        guard Storage.shared.device.value == "Trio" else { return nil }
        return report.value?.sensors
    }

    /// When Trio last changed the sensor it loops from; nil when it never did. No delta is worked out
    /// from a reading before it to one after it (SensorChange).
    static var sensorChangedAt: Date? {
        trioSensors?.activeSince
    }

    /// Whether the step from the reading at `previous` to the one at `newest`, in seconds since 1970,
    /// goes from one of Trio's sensors to the other: there is no delta for it.
    static func isAcrossSensors(_ previous: TimeInterval, _ newest: TimeInterval) -> Bool {
        SensorChange.isBetween(previous, newest, changedAt: sensorChangedAt?.timeIntervalSince1970)
    }

    /// When the session of the sensor Trio loops from started, written as Nightscout writes a Sensor
    /// Start's `created_at`; nil when Trio does not say. Nightscout's newest Sensor Start is the other
    /// sensor's after a swap back.
    static var sensorSessionStartText: String? {
        trioSensors?.activeSessionStart.map(SensorChange.isoText)
    }

    // MARK: Devicestatus

    /// Reads openaps.cgmSensors from a devicestatus; without it the swap is not available.
    static func note(openaps: [String: AnyObject], createdAt: String?) {
        let next = TrioSensorsReport(sensors: TrioSensors(json: openaps["cgmSensors"]), at: TrioSensors.date(createdAt))
        shared.onMain {
            if report.value != next { report.value = next }
            shared.check(next)
        }
    }

    /// A devicestatus's word on the sensors. It takes over from a reply once it says the same or is
    /// newer, and it confirms a command that got no reply when it shows the sensor asked for. Main thread.
    func check(_ report: TrioSensorsReport?, now: Date = Date()) {
        if let replied, Self.overtakes(report, replied) { self.replied = nil }
        guard let awaiting, now <= awaiting.until, let report, let sensors = report.sensors,
              TrioSensors.same(sensors.active, awaiting.target), Self.isLater(report, than: sentWith)
        else { return }
        // The reply did not reach this device. It still counts if it comes: it has Trio's own words.
        self.awaiting = nil
        finish(Outcome(
            success: true,
            message: Self.seenMessage,
            sensors: SensorSwapReply.Sensors(active: sensors.active, secondary: sensors.secondary, swapped: true)
        ))
    }

    /// Whether a devicestatus takes over from Trio's reply: it names the same two sensors, or it was
    /// uploaded well after the reply came.
    static func overtakes(_ report: TrioSensorsReport?, _ replied: Replied) -> Bool {
        guard let report else { return false }
        if let sensors = report.sensors,
           TrioSensors.same(sensors.active, replied.sensors.active), TrioSensors.same(sensors.secondary, replied.sensors.secondary)
        {
            return true
        }
        if let at = report.at, at.timeIntervalSince(replied.at) > clearlyNewer { return true }
        return false
    }

    /// Whether a devicestatus was uploaded after the one known at the send. Both times are Nightscout's,
    /// so no clock of this device is compared with them. Without both times there is no telling.
    static func isLater(_ report: TrioSensorsReport, than known: TrioSensorsReport?) -> Bool {
        guard let known else { return true }
        guard let at = report.at, let knownAt = known.at else { return false }
        return at > knownAt
    }

    // MARK: Sending

    /// Sends the command to loop from `transmitter`; device authentication has passed. Main thread.
    func send(transmitter: String) {
        let id = UUID().uuidString
        begin(target: transmitter, commandID: id)
        LogManager.shared.log(category: .apns, message: "Sending swap_sensor transmitter=\(transmitter)")
        sender(transmitter, id) { [weak self] success, error in
            guard !success else { return }
            self?.onMain {
                guard let self, self.commandID == id, self.isSending else { return }
                self.finish(Outcome(success: false, message: error ?? "The command was not sent.", sensors: nil))
            }
        }
    }

    /// Waits for the reply to the command `commandID`, for at most two minutes. Main thread.
    func begin(target: String, commandID id: String, now: Date = Date()) {
        commandID = id
        awaiting = (target, now.addingTimeInterval(Self.confirmWindow))
        sentWith = latestReport()
        phase = .sending(target: target)
        arm(Self.replyTimeout) { [weak self] in self?.expire() }
    }

    /// No reply came in time. A late one still counts, and so does a devicestatus that shows the change.
    func expire() {
        guard isSending else { return }
        finish(Outcome(success: false, message: Self.noReplyMessage, sensors: nil))
    }

    // MARK: Trio's reply

    /// A push from Trio. Called for every reply; the one to the command sent last counts, once.
    func noteReply(_ userInfo: [AnyHashable: Any]) {
        guard let reply = SensorSwapReply(userInfo: userInfo) else { return }
        onMain { self.take(reply) }
    }

    /// Trio's reply to the command sent last: its sensors show at once. A reply read later, from
    /// Notification Center or when its alert is tapped, is as old as Trio says it is. Main thread.
    func take(_ reply: SensorSwapReply, now: Date = Date()) {
        guard reply.commandID == commandID else { return }
        commandID = nil
        awaiting = nil
        if let sensors = reply.sensors { replied = Replied(sensors: sensors, at: min(reply.at ?? now, now)) }
        finish(Outcome(
            success: reply.success,
            message: reply.message ?? (reply.success ? "Trio confirmed the command." : "Trio did not change the sensor."),
            sensors: reply.sensors
        ))
        check(latestReport())
        fetchStatusSoon()
    }

    /// A reply that came while LoopFollow was not on screen waits in Notification Center: reads it there.
    func readDeliveredReplies() {
        guard let id = commandID else { return }
        UNUserNotificationCenter.current().getDeliveredNotifications { [weak self] notifications in
            let reply = notifications
                .compactMap { SensorSwapReply(userInfo: $0.request.content.userInfo) }
                .first { $0.commandID == id }
            guard let reply else { return }
            self?.onMain { self?.take(reply) }
        }
    }

    /// The screen opened: a reply may wait in Notification Center, and the newest devicestatus is wanted.
    func screenAppeared() {
        readDeliveredReplies()
        fetchStatus()
    }

    /// The result has been seen: leaving the screen clears it.
    func dismissResult() {
        if case .finished = phase { phase = .idle }
    }

    // MARK: Private

    private func finish(_ outcome: Outcome) {
        timeout?.cancel()
        timeout = nil
        phase = .finished(outcome)
        LogManager.shared.log(category: .apns, message: "swap_sensor \(outcome.success ? "done" : "not done"): \(outcome.message)")
    }

    /// Fetches the devicestatus while Trio's reply is ahead of it: Trio uploads one right after a swap.
    private func fetchStatusSoon() {
        for delay in fetchDelays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.replied != nil else { return }
                self.fetchStatus()
            }
        }
    }

    private func arm(_ seconds: TimeInterval, _ work: @escaping () -> Void) {
        timeout?.cancel()
        let item = DispatchWorkItem(block: work)
        timeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }
}
