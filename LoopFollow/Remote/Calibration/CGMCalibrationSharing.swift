// LoopFollow
// CGMCalibrationSharing.swift

// Fork-only.

import Foundation

/// A calibration sent from one device shows as a calibration on all of the patient's devices.
/// Trio answers only the device that sent it, so that device lists its calibrations of the last
/// day, with where each stands, in a client setting; LF Hub joins the lists into its bundle's
/// "calibrations" part, with who sent each, and every device draws the others' as its own: the
/// ring on the graph with its status, and the details page.
enum CGMCalibrationSharing {
    /// The client setting that lists the calibrations this device sent.
    static let key = "lfCalibrations"
    /// A calibration is listed this long after its finger stick.
    static let listedFor: TimeInterval = 24 * 3600
    static let maxListed = 12

    /// This device's calibrations of the last day, as the hub's JSON has them:
    /// `[{"id", "at" (the finger stick, Unix seconds), "mgdl", "status", "statusAt", "sentAt"}]`.
    static func list(records: [CGMCalibrationRecord], now: Date = Date()) -> [[String: Any]] {
        records
            .filter { now.timeIntervalSince($0.measuredAt) < listedFor }
            .sorted { $0.measuredAt < $1.measuredAt }
            .suffix(maxListed)
            .map { record -> [String: Any] in
                ["id": record.commandID,
                 "at": record.measuredAt.timeIntervalSince1970,
                 "mgdl": record.glucose,
                 "status": record.status.rawValue,
                 "statusAt": (record.current?.at ?? record.sentAt).timeIntervalSince1970,
                 "sentAt": record.sentAt.timeIntervalSince1970]
            }
    }

    /// For HubClient.currentClientSettings(). Always there, also when empty, so a calibration that
    /// aged out leaves the hub's list.
    static func addClientSetting(to settings: inout [String: Any]) {
        settings[key] = list(records: CGMCalibrationStore.load())
    }

    /// The calibrations in the hub's bundle part "calibrations",
    /// `{"calibrations": [{"id", "at", "mgdl", "status", "statusAt", "sentAt", "by"}]}`, as records:
    /// sent by `by`, standing at `status`. Nil when the data is not that, so nothing is concluded from it.
    static func records(from data: Data, mmol: Bool) -> [CGMCalibrationRecord]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let listed = root["calibrations"] as? [[String: Any]]
        else { return nil }
        var records: [CGMCalibrationRecord] = []
        for entry in listed {
            guard let id = entry["id"] as? String, !id.isEmpty,
                  let at = (entry["at"] as? NSNumber)?.doubleValue, at > 0,
                  let mgdl = (entry["mgdl"] as? NSNumber)?.doubleValue, mgdl.isFinite, mgdl >= 20, mgdl <= 600,
                  let status = (entry["status"] as? String).flatMap(CGMCalibrationStatus.init(rawValue:))
            else { continue }
            let sentAt = Date(timeIntervalSince1970: (entry["sentAt"] as? NSNumber)?.doubleValue ?? at)
            let statusAt = Date(timeIntervalSince1970: (entry["statusAt"] as? NSNumber)?.doubleValue ?? sentAt.timeIntervalSince1970)
            var events = [CGMCalibrationEvent(status: .sent, at: sentAt, reason: nil, local: true)]
            if status != .sent {
                events.append(CGMCalibrationEvent(status: status, at: statusAt, reason: nil, local: status == .notSent))
            }
            let by = (entry["by"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            records.append(CGMCalibrationRecord(commandID: id, glucose: Int(mgdl.rounded()),
                                                measuredAt: Date(timeIntervalSince1970: at), sentAt: sentAt,
                                                sentBy: by.isEmpty ? "Another device" : by, mmol: mmol,
                                                flags: [], events: events))
        }
        return records
    }

    /// This device's calibrations with the others' the hub lists, oldest finger stick first. One this
    /// device sent is its own record, which has every reply.
    static func joined(own: [CGMCalibrationRecord], others: [CGMCalibrationRecord]) -> [CGMCalibrationRecord] {
        let mine = Set(own.map(\.commandID))
        return (own + others.filter { !mine.contains($0.commandID) }).sorted { $0.measuredAt < $1.measuredAt }
    }
}
