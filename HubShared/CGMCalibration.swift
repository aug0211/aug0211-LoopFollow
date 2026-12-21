// LoopFollow
// CGMCalibration.swift

import Foundation
import UserNotifications

/// Remote CGM calibration (Trio's `calibrate` command): a finger stick sent to Trio, which passes it to
/// the sensor as if it had been entered in the CGM's own settings. Trio replies twice, each reply with a
/// `calibration` object: first `refused` or `queued`, then, after `queued`, the sensor's answer or why it
/// ended unsent. LoopFollow keeps each calibration, keyed by its command id, in the App Group, where the
/// notification service extension records the replies that arrive while the app is not on screen.

/// Where a calibration stands. `sent` and `notSent` are LoopFollow's own; the others are Trio's.
enum CGMCalibrationStatus: String, Codable, Sendable, CaseIterable {
    /// Sent to Trio; no reply yet.
    case sent
    /// The command did not reach Trio (the push failed).
    case notSent = "not_sent"
    /// Trio did not pass it to the sensor.
    case refused
    /// Passed to the CGM; it applies at the sensor's next connection, within about 5 minutes.
    case queued
    /// The sensor took it. A G6 transmitter only confirms receipt.
    case accepted
    /// The sensor refused it.
    case rejected
    /// Not applied: the sensor did not connect within 5 minutes of the finger stick.
    case expired
    /// Not applied: a newer calibration took its place first.
    case replaced
    /// No answer in time, from Trio or, when LoopFollow stops waiting, from anyone.
    case unknown

    /// The statuses a reply from Trio can carry.
    static let trioStatuses: Set<CGMCalibrationStatus> = [.refused, .queued, .accepted, .rejected, .expired, .replaced, .unknown]

    /// No further status is expected.
    var isFinal: Bool { self != .sent && self != .queued }

    var isFailure: Bool { isFinal && self != .accepted }

    var label: String {
        switch self {
        case .sent: return "Sent, waiting for Trio"
        case .notSent: return "Not sent"
        case .refused: return "Refused by Trio"
        case .queued: return "Queued for the sensor"
        case .accepted: return "Accepted by the sensor"
        case .rejected: return "Rejected by the sensor"
        case .expired: return "Expired, not applied"
        case .replaced: return "Replaced, not applied"
        case .unknown: return "Unknown"
        }
    }

    /// The badge on the graph marker.
    var symbol: String {
        switch self {
        case .sent: return "ellipsis"
        case .queued: return "clock.fill"
        case .accepted: return "checkmark"
        case .notSent, .refused, .rejected, .expired: return "xmark"
        case .replaced: return "arrow.left.arrow.right"
        case .unknown: return "questionmark"
        }
    }
}

/// One status change of a calibration.
struct CGMCalibrationEvent: Codable, Equatable, Sendable {
    let status: CGMCalibrationStatus
    let at: Date
    let reason: String?
    /// Set by LoopFollow itself (sent, not sent, no answer in time), not by a reply from Trio.
    let local: Bool
}

/// A warning shown before sending, kept with the calibration once it is sent anyway.
struct CGMCalibrationFlag: Codable, Equatable, Sendable, Identifiable {
    /// The check: "changing", "unstable", "insulin", "carbs", "forecast", "exercise", "gap", "range",
    /// "newSensor", "noReadings" or "tooOld".
    let id: String
    let title: String
    let detail: String
    /// The calibration cannot be sent (the finger stick is too old).
    let blocks: Bool
}

struct CGMCalibrationRecord: Codable, Equatable, Sendable, Identifiable {
    let commandID: String
    /// The finger stick, mg/dL.
    var glucose: Int
    var measuredAt: Date
    var sentAt: Date
    /// Who sent it: the remote user name of the phone that sent it.
    var sentBy: String
    /// The sender's units, for the alerts of its replies.
    var mmol: Bool
    /// The warnings shown before sending, that the sender sent it anyway with.
    var flags: [CGMCalibrationFlag]
    /// Every status change, oldest first.
    var events: [CGMCalibrationEvent]

    var id: String { commandID }

    /// LoopFollow stops waiting for an answer this long after `queued`, or after sending when Trio
    /// does not answer at all, and marks the calibration unknown.
    static let answerWait: TimeInterval = 15 * 60

    /// The event the calibration stands at: Trio's final answer, else LoopFollow's own final status,
    /// else queued, else sent. A late answer from Trio replaces LoopFollow's unknown.
    var current: CGMCalibrationEvent? {
        let trio = events.filter { !$0.local }
        if let final = trio.filter(\.status.isFinal).max(by: { $0.at < $1.at }) { return final }
        if let final = events.filter({ $0.local && $0.status.isFinal }).max(by: { $0.at < $1.at }) { return final }
        if let queued = trio.first(where: { $0.status == .queued }) { return queued }
        return events.first
    }

    var status: CGMCalibrationStatus { current?.status ?? .sent }
    var reason: String? { current?.reason }
    var queuedAt: Date? { events.first { !$0.local && $0.status == .queued }?.at }

    /// When LoopFollow stops waiting for Trio; nil once the calibration has a final status.
    var answerDue: Date? {
        guard !status.isFinal else { return nil }
        return (queuedAt ?? sentAt).addingTimeInterval(Self.answerWait)
    }

    /// Whether `event` adds anything: Trio's statuses count once each, as the app and the extension
    /// both record the same reply.
    func adds(_ event: CGMCalibrationEvent) -> Bool {
        !events.contains { $0.status == event.status && $0.local == event.local }
    }

    /// Marks the calibration unknown when its answer is overdue at `now`. Returns whether it changed.
    mutating func expireIfOverdue(now: Date) -> Bool {
        guard let due = answerDue, now >= due else { return false }
        let reason = queuedAt == nil
            ? "Trio did not answer within 15 minutes."
            : "no answer from Trio within 15 minutes of queuing it for the sensor."
        events.append(CGMCalibrationEvent(status: .unknown, at: due, reason: reason, local: true))
        return true
    }

    /// The finger stick as the sender reads it.
    var valueText: String { CGMCalibrationText.glucose(glucose, mmol: mmol) }
}

/// Calibrations kept in the App Group, shared with the notification service extension.
enum CGMCalibrationStore {
    private static let key = "cgmCalibrations"
    /// A calibration is kept this long after it was sent, for the graph and its details.
    static let keepFor: TimeInterval = 30 * 24 * 3600
    static let maxKept = 300

    private static let lock = NSLock()
    private static var defaults: UserDefaults? { UserDefaults(suiteName: AppGroupID.current()) }

    static func load(now: Date = Date()) -> [CGMCalibrationRecord] {
        lock.withLock { read(now: now) }
    }

    /// Loads, changes and saves the calibrations in one step; tells the app when they changed.
    @discardableResult
    static func update(now: Date = Date(), _ change: (inout [CGMCalibrationRecord]) -> Void) -> [CGMCalibrationRecord] {
        let (records, changed) = lock.withLock { () -> ([CGMCalibrationRecord], Bool) in
            let old = read(now: now)
            var records = old
            change(&records)
            guard records != old else { return (records, false) }
            write(records, now: now)
            return (records, true)
        }
        if changed { postChanged() }
        return records
    }

    private static func read(now: Date) -> [CGMCalibrationRecord] {
        guard let data = defaults?.data(forKey: key),
              let records = try? JSONDecoder().decode([CGMCalibrationRecord].self, from: data)
        else { return [] }
        return records.filter { now.timeIntervalSince($0.sentAt) < keepFor }
    }

    private static func write(_ records: [CGMCalibrationRecord], now: Date) {
        let kept = Array(records.filter { now.timeIntervalSince($0.sentAt) < keepFor }
            .sorted { $0.sentAt < $1.sentAt }
            .suffix(maxKept))
        if kept.isEmpty {
            defaults?.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(kept) {
            defaults?.set(data, forKey: key)
        }
    }

    /// The Darwin notification that tells LoopFollow, while it runs, that the extension changed the
    /// calibrations. Named for this build's App Group.
    static var changedNotificationName: String { "\(AppGroupID.current()).cgmCalibrationsChanged" }

    private static func postChanged() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(changedNotificationName as CFString), nil, nil, true)
    }

    /// Records a reply from Trio. A calibration LoopFollow has no record of (sent before the app's
    /// data was cleared) is recorded from the reply. Returns the calibration and whether the reply
    /// was new to it.
    @discardableResult
    static func apply(_ reply: CGMCalibrationReply, receivedAt: Date) -> (record: CGMCalibrationRecord, isNew: Bool) {
        var result: (CGMCalibrationRecord, Bool)?
        update { records in
            let event = CGMCalibrationEvent(status: reply.status, at: receivedAt, reason: reply.reason, local: false)
            if let index = records.firstIndex(where: { $0.commandID == reply.commandID }) {
                let isNew = records[index].adds(event)
                if isNew {
                    records[index].events.append(event)
                    records[index].glucose = reply.glucose
                    records[index].measuredAt = reply.measuredAt
                }
                result = (records[index], isNew)
            } else {
                let record = CGMCalibrationRecord(
                    commandID: reply.commandID, glucose: reply.glucose, measuredAt: reply.measuredAt,
                    sentAt: reply.measuredAt, sentBy: "Unknown", mmol: false, flags: [], events: [event]
                )
                records.append(record)
                result = (record, true)
            }
        }
        return result!
    }
}

/// The parts of Trio's reply to a `calibrate` command that LoopFollow reads.
struct CGMCalibrationReply: Equatable, Sendable {
    static let commandType = "calibrate"

    let commandID: String
    let status: CGMCalibrationStatus
    let glucose: Int
    let measuredAt: Date
    let reason: String?

    init(commandID: String, status: CGMCalibrationStatus, glucose: Int, measuredAt: Date, reason: String?) {
        self.commandID = commandID
        self.status = status
        self.glucose = glucose
        self.measuredAt = measuredAt
        self.reason = reason
    }

    /// Nil for a push that is not a reply to a calibration, or one without its command id.
    init?(userInfo: [AnyHashable: Any]) {
        guard userInfo["command_type"] as? String == Self.commandType,
              let commandID = userInfo["command_id"] as? String, !commandID.isEmpty,
              let calibration = userInfo["calibration"] as? [String: Any],
              let raw = calibration["status"] as? String,
              let status = CGMCalibrationStatus(rawValue: raw), CGMCalibrationStatus.trioStatuses.contains(status),
              let glucose = (calibration["glucose"] as? NSNumber)?.doubleValue,
              let measuredAt = (calibration["measured_at"] as? NSNumber)?.doubleValue
        else { return nil }
        let reason = (calibration["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(
            commandID: commandID,
            status: status,
            glucose: Int(glucose.rounded()),
            measuredAt: Date(timeIntervalSince1970: measuredAt),
            reason: reason?.isEmpty == false ? reason : nil
        )
    }
}

/// The alerts for a calibration's status changes.
enum CGMCalibrationText {
    static func glucose(_ mgdl: Int, mmol: Bool) -> String {
        mmol ? String(format: "%.1f mmol/L", Double(mgdl) / 18.0182) : "\(mgdl) mg/dL"
    }

    /// A reason from Trio as a clause: no final period.
    private static func clause(_ reason: String?) -> String? {
        guard var text = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// What to do next after a failure.
    static func suggestion(_ status: CGMCalibrationStatus, reason: String?) -> String? {
        let reason = (reason ?? "").lowercased()
        switch status {
        case .refused:
            if reason.contains("dexcom app") { return "Calibrate it in the Dexcom app instead." }
            if reason.contains("warming up") { return "Try again after warmup." }
            if reason.contains("minutes old") || reason.contains("future") {
                return "Take a fresh finger stick and send it within 5 minutes."
            }
            if reason.contains("outside") { return "Check the meter reading, then try again." }
            return "Check the CGM in Trio before trying again."
        case .rejected:
            if reason.contains("too far") {
                return "Wash and dry hands, check with a fresh finger stick, and try again once glucose is steady."
            }
            if reason.contains("factory calibration") { return "The sensor is not taking calibrations now; check the CGM in Trio." }
            return "Wait until glucose is steady, then try again."
        case .expired:
            return "Check that Trio is connected to the sensor, then try again with a fresh finger stick."
        case .replaced:
            return "Check the newer calibration's status."
        case .unknown:
            return "Check the CGM in Trio before calibrating again."
        case .notSent:
            return "Check the connection, then try again."
        case .sent, .queued, .accepted:
            return nil
        }
    }

    struct Alert: Equatable {
        let title: String
        let body: String
        let level: UNNotificationInterruptionLevel
        let sound: Bool
    }

    /// The alert for `record` reaching `status`: accepted is quiet; a failure is prominent, with
    /// its reason and what to do next.
    static func alert(_ status: CGMCalibrationStatus, record: CGMCalibrationRecord, reason: String?) -> Alert {
        let value = record.valueText
        let why = clause(reason)
        func failure(_ title: String, _ lead: String) -> Alert {
            let body = [why.map { "\(lead): \($0)." } ?? "\(lead).", suggestion(status, reason: reason)]
                .compactMap { $0 }
                .joined(separator: " ")
            return Alert(title: title, body: body, level: .timeSensitive, sound: true)
        }
        switch status {
        case .sent:
            return Alert(title: "Calibration sent", body: "\(value) sent to Trio.", level: .active, sound: false)
        case .queued:
            return Alert(title: "Calibration queued",
                         body: "\(value) sent to the sensor. It applies at the sensor's next connection, within about 5 minutes.",
                         level: .active, sound: true)
        case .accepted:
            return Alert(title: "Calibration accepted", body: "The sensor took \(value).", level: .passive, sound: false)
        case .refused:
            return failure("Calibration not sent", "Trio did not send \(value) to the sensor")
        case .rejected:
            return failure("Calibration rejected", "The sensor refused \(value)")
        case .expired:
            return failure("Calibration not applied", "\(value) was not applied")
        case .replaced:
            return failure("Calibration replaced", "\(value) was not applied")
        case .unknown:
            return failure("Calibration status unknown", "The outcome of \(value) is unknown")
        case .notSent:
            return failure("Calibration not sent", "\(value) did not reach Trio")
        }
    }

    static func apply(_ alert: Alert, to content: UNMutableNotificationContent) {
        content.title = alert.title
        content.body = alert.body
        content.interruptionLevel = alert.level
        content.sound = alert.sound ? .default : nil
        content.threadIdentifier = "cgm-calibration"
    }
}

/// The local alert for a calibration whose answer is overdue: scheduled when it is sent, moved to 15
/// minutes after `queued`, and removed when the final answer comes.
enum CGMCalibrationTimeout {
    static let userInfoKey = "cgmCalibrationTimeout"

    static func identifier(_ commandID: String) -> String { "cgm-calibration-timeout-\(commandID)" }

    static func schedule(_ record: CGMCalibrationRecord, now: Date = Date()) async {
        guard let due = record.answerDue else {
            cancel(record.commandID)
            return
        }
        var overdue = record
        _ = overdue.expireIfOverdue(now: due)
        let content = UNMutableNotificationContent()
        CGMCalibrationText.apply(CGMCalibrationText.alert(.unknown, record: record, reason: overdue.reason), to: content)
        content.userInfo = [userInfoKey: record.commandID]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(due.timeIntervalSince(now), 1), repeats: false)
        let request = UNNotificationRequest(identifier: identifier(record.commandID), content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(request)
    }

    static func cancel(_ commandID: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier(commandID)])
    }

    /// Records a reply that reached the extension or the app: the calibration's status, and its overdue
    /// alert moved or removed. Returns the calibration and whether the reply was new to it.
    static func handle(_ reply: CGMCalibrationReply, receivedAt: Date) async -> (record: CGMCalibrationRecord, isNew: Bool) {
        let result = CGMCalibrationStore.apply(reply, receivedAt: receivedAt)
        if result.record.status.isFinal {
            cancel(reply.commandID)
        } else if result.isNew {
            await schedule(result.record, now: receivedAt)
        }
        return result
    }
}
