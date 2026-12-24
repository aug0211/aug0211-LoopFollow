// LoopFollow
// CGMCalibrationCenter.swift

// Fork-only: remote CGM calibration on the app's side: sending, the replies that reach the app, the
// overdue answer, and the finger sticks Nightscout keeps as "mbg" entries. The notification service
// extension records the replies that arrive while LoopFollow is not on screen (HubShared/CGMCalibration.swift).

import Combine
import Foundation
import UIKit
import UserNotifications

// MARK: - Finger sticks in Nightscout's entries

/// Nightscout entries of type "mbg": finger sticks entered in Trio, and the one each calibration was
/// made with. They are no CGM readings, so they stay out of the CGM line; the graph draws them as
/// finger sticks, or as the calibration they belong to. Set and read on the main queue.
final class ManualGlucoseEntries {
    static let shared = ManualGlucoseEntries()
    private init() {}

    struct Entry: Equatable {
        let date: Date
        let mgdl: Int
    }

    private(set) var entries: [Entry] = []

    /// Nightscout's entries (dates in seconds) without the finger sticks, which are kept here.
    func keep(from data: [ShareGlucoseData]) -> [ShareGlucoseData] {
        var readings: [ShareGlucoseData] = []
        var manual: [Entry] = []
        readings.reserveCapacity(data.count)
        for entry in data {
            if entry.type == "mbg" {
                manual.append(Entry(date: Date(timeIntervalSince1970: entry.date), mgdl: entry.sgv))
            } else {
                readings.append(entry)
            }
        }
        if manual != entries { entries = manual }
        return readings
    }

    /// A calibration's finger stick: Trio stores it at its time, with its value.
    static func matches(_ entry: Entry, _ record: CGMCalibrationRecord) -> Bool {
        abs(entry.date.timeIntervalSince(record.measuredAt)) <= 60 && abs(entry.mgdl - record.glucose) <= 1
    }

    /// The finger sticks to draw as BG checks: those no calibration made, and that no
    /// BG Check treatment already shows.
    func dots(besides bgChecks: [ShareGlucoseData], calibrations: [CGMCalibrationRecord]) -> [ShareGlucoseData] {
        entries
            .filter { entry in !calibrations.contains { Self.matches(entry, $0) } }
            .filter { entry in
                !bgChecks.contains { abs($0.date - entry.date.timeIntervalSince1970) <= 60 && abs($0.sgv - entry.mgdl) <= 1 }
            }
            .map { ShareGlucoseData(sgv: $0.mgdl, date: $0.date.timeIntervalSince1970, direction: "") }
    }
}

// MARK: - Graph marks

/// A calibration on the graph: a ring at the finger stick with a badge for its status.
struct CGMCalibrationMark: Identifiable, Equatable {
    let id: String
    let date: Date
    let mgdl: Double
    let status: CGMCalibrationStatus
    let pillText: String

    static func marks(pillTime: (Date) -> String) -> [CGMCalibrationMark] {
        CGMCalibrationRecords.current.map { record in
            let value = Localizer.toDisplayUnits(String(record.glucose))
            return CGMCalibrationMark(
                id: record.commandID,
                date: record.measuredAt,
                mgdl: Double(record.glucose),
                status: record.status,
                pillText: "Calibration\n\(value)\n\(record.status.label)\n\(pillTime(record.measuredAt))"
            )
        }
    }
}

/// The calibrations as CGMCalibrationCenter last published them, for the graph, which is not on
/// the main actor. Set and read on the main queue.
enum CGMCalibrationRecords {
    static var current: [CGMCalibrationRecord] = []
}

// MARK: - The app's side

@MainActor
final class CGMCalibrationCenter: ObservableObject {
    static let shared = CGMCalibrationCenter()

    /// Every calibration this device sent that is kept, oldest first.
    @Published private(set) var records: [CGMCalibrationRecord] = []
    /// The calibrations LF Hub lists that other devices sent.
    @Published private(set) var others: [CGMCalibrationRecord] = []

    /// Replies still in Notification Center this recent are read again when the app opens.
    private static let replyLookback: TimeInterval = 2 * 3600

    private var overdueTimer: Timer?
    private var activeObserver: NSObjectProtocol?

    private init() {
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in CGMCalibrationCenter.shared.readDeliveredReplies() }
        }
        // The notification service extension recorded a reply while the app runs.
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in Task { @MainActor in CGMCalibrationCenter.shared.refresh() } },
            CGMCalibrationStore.changedNotificationName as CFString, nil, .deliverImmediately
        )
        refresh()
    }

    /// Offered when Trio Remote Control targets a Trio whose Nightscout profile lists "calibrate".
    /// Older Trio builds reply "unsupported command type".
    static var isAvailable: Bool {
        TrioMealTreatment.remoteControlActive(remoteType: Storage.shared.remoteType.value, device: Storage.shared.device.value)
            && Storage.shared.remoteCommands.value.contains(TRCCommandType.calibrate.rawValue)
    }

    /// Sends a calibration with the flags the sender saw and sent it anyway with. Returns the error
    /// when the command did not reach Trio.
    func send(glucose: Int, measuredAt: Date, flags: [CGMCalibrationFlag]) async -> String? {
        let now = Date()
        let user = Storage.shared.user.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = CGMCalibrationRecord(
            commandID: UUID().uuidString,
            glucose: glucose,
            measuredAt: measuredAt,
            sentAt: now,
            sentBy: user.isEmpty ? UIDevice.current.name : user,
            mmol: Storage.shared.units.value != "mg/dL",
            flags: flags,
            events: [CGMCalibrationEvent(status: .sent, at: now, reason: nil, local: true)]
        )
        CGMCalibrationStore.update { $0.append(record) }
        await CGMCalibrationTimeout.schedule(record, now: now)
        refresh()
        LogManager.shared.log(category: .apns, message: "Calibration \(glucose) mg/dL measured \(measuredAt) sent to Trio, \(flags.count) warning(s)")

        let (success, error) = await withCheckedContinuation { (continuation: CheckedContinuation<(Bool, String?), Never>) in
            PushNotificationManager().sendCalibrationPushNotification(glucose: glucose, measuredAt: measuredAt, commandID: record.commandID) {
                continuation.resume(returning: ($0, $1))
            }
        }
        guard !success else { return nil }
        let reason = error ?? "The command could not be sent."
        CGMCalibrationStore.update { records in
            guard let index = records.firstIndex(where: { $0.commandID == record.commandID }) else { return }
            records[index].events.append(CGMCalibrationEvent(status: .notSent, at: Date(), reason: reason, local: true))
        }
        CGMCalibrationTimeout.cancel(record.commandID)
        LogManager.shared.log(category: .apns, message: "Calibration not sent: \(reason)")
        refresh()
        return reason
    }

    /// A reply from Trio, or the overdue alert, that reached the app.
    func handle(_ userInfo: [AnyHashable: Any], receivedAt: Date) {
        if userInfo[CGMCalibrationTimeout.userInfoKey] != nil {
            refresh()
            return
        }
        guard let reply = CGMCalibrationReply(userInfo: userInfo) else { return }
        Task {
            let (_, isNew) = await CGMCalibrationTimeout.handle(reply, receivedAt: receivedAt)
            if isNew { LogManager.shared.log(category: .apns, message: "Calibration reply: \(reply.status.rawValue)") }
            refresh()
        }
    }

    /// Whether `userInfo` is a calibration reply or overdue alert, which the app shows as the
    /// extension shaped it.
    nonisolated static func isCalibration(_ userInfo: [AnyHashable: Any]) -> Bool {
        userInfo[CGMCalibrationTimeout.userInfoKey] != nil || CGMCalibrationReply(userInfo: userInfo) != nil
    }

    /// Records the replies still in Notification Center, for any the extension did not.
    func readDeliveredReplies() {
        refresh()
        Task {
            let since = Date().addingTimeInterval(-Self.replyLookback)
            let replies = await UNUserNotificationCenter.current().deliveredNotifications()
                .filter { $0.date > since }
                .sorted { $0.date < $1.date }
                .compactMap { notification -> (CGMCalibrationReply, Date)? in
                    CGMCalibrationReply(userInfo: notification.request.content.userInfo).map { ($0, notification.date) }
                }
            for (reply, receivedAt) in replies {
                _ = await CGMCalibrationTimeout.handle(reply, receivedAt: receivedAt)
            }
            refresh()
        }
    }

    /// Publishes the calibrations, marks overdue ones unknown, and checks again when the next one is due.
    func refresh() {
        let now = Date()
        let stored = CGMCalibrationStore.update(now: now) { records in
            for index in records.indices {
                _ = records[index].expireIfOverdue(now: now)
            }
        }
        if stored != records {
            records = stored
            publish()
            // HubClient uploads the client settings, with this device's calibrations, when they differ from the last it sent.
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }
        overdueTimer?.invalidate()
        overdueTimer = nil
        if let next = stored.compactMap(\.answerDue).min() {
            overdueTimer = Timer.scheduledTimer(withTimeInterval: max(next.timeIntervalSinceNow, 0) + 1, repeats: false) { _ in
                Task { @MainActor in CGMCalibrationCenter.shared.refresh() }
            }
        }
    }

    /// This device's calibrations and the others', for the graph, the alarm and the details page.
    private func publish() {
        let all = CGMCalibrationSharing.joined(own: records, others: others)
        guard all != CGMCalibrationRecords.current else { return }
        CGMCalibrationRecords.current = all
        MainViewController.shared?.chartModel.rebuild()
    }

    /// LF Hub's list of the calibrations the patient's devices sent, from its bundle: those other
    /// devices sent show here as calibrations too.
    nonisolated static func takeShared(_ data: Data) {
        Task { @MainActor in
            let center = CGMCalibrationCenter.shared
            guard let listed = CGMCalibrationSharing.records(from: data, mmol: Storage.shared.units.value != "mg/dL"),
                  listed != center.others
            else { return }
            center.others = listed
            center.publish()
        }
    }

    func record(_ commandID: String) -> CGMCalibrationRecord? {
        records.first { $0.commandID == commandID } ?? others.first { $0.commandID == commandID }
    }
}
