// LoopFollow
// CGMCalibrationSharing.swift

// Fork-only.

import Foundation

/// A calibration sent from one device shows as a calibration on all of the patient's devices.
/// Trio answers only the device that sent it, so that device lists its calibrations of the last
/// day, with where each stands, in a client setting; LF Hub joins the lists into its bundle's
/// "calibrations" part, with who sent each, and every device draws the others' as its own: the
/// ring on the graph with its status, and the details page with every status change and the
/// warnings the sender saw.
enum CGMCalibrationSharing {
    /// The client setting that lists the calibrations this device sent.
    static let key = "lfCalibrations"
    /// A calibration is listed this long after its finger stick.
    static let listedFor: TimeInterval = 24 * 3600
    static let maxListed = 12

    /// This device's calibrations of the last day, as the hub's JSON has them:
    /// `[{"id", "at" (the finger stick, Unix seconds), "mgdl", "status", "statusAt", "sentAt",
    /// "events": [{"status", "at", "reason", "local"}], "flags": [{"id", "title", "detail", "blocks"}]}]`.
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
                 "sentAt": record.sentAt.timeIntervalSince1970,
                 "events": record.events.suffix(maxDetails).map { event -> [String: Any] in
                     var listed: [String: Any] = ["status": event.status.rawValue, "at": event.at.timeIntervalSince1970,
                                                  "local": event.local]
                     if let reason = event.reason, !reason.isEmpty { listed["reason"] = String(reason.prefix(300)) }
                     return listed
                 },
                 "flags": record.flags.prefix(maxDetails).map { flag -> [String: Any] in
                     ["id": String(flag.id.prefix(40)), "title": String(flag.title.prefix(160)),
                      "detail": String(flag.detail.prefix(500)), "blocks": flag.blocks]
                 }]
            }
    }

    /// The most status changes or warnings listed with one calibration, as LF Hub passes on.
    static let maxDetails = 12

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
            // The sender's own status changes; from a sender or hub that lists none, the two known.
            var events = (entry["events"] as? [[String: Any]] ?? []).compactMap { listed -> CGMCalibrationEvent? in
                guard let status = (listed["status"] as? String).flatMap(CGMCalibrationStatus.init(rawValue:)),
                      let at = (listed["at"] as? NSNumber)?.doubleValue, at > 0
                else { return nil }
                return CGMCalibrationEvent(status: status, at: Date(timeIntervalSince1970: at), reason: listed["reason"] as? String,
                                           local: listed["local"] as? Bool ?? false)
            }
            if events.isEmpty {
                events = [CGMCalibrationEvent(status: .sent, at: sentAt, reason: nil, local: true)]
                if status != .sent {
                    events.append(CGMCalibrationEvent(status: status, at: statusAt, reason: nil, local: status == .notSent))
                }
            }
            let flags = (entry["flags"] as? [[String: Any]] ?? []).compactMap { listed -> CGMCalibrationFlag? in
                guard let id = listed["id"] as? String, let title = listed["title"] as? String else { return nil }
                return CGMCalibrationFlag(id: id, title: title, detail: listed["detail"] as? String ?? "",
                                          blocks: listed["blocks"] as? Bool ?? false)
            }
            let by = (entry["by"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            records.append(CGMCalibrationRecord(commandID: id, glucose: Int(mgdl.rounded()),
                                                measuredAt: Date(timeIntervalSince1970: at), sentAt: sentAt,
                                                sentBy: by.isEmpty ? "Another device" : by, mmol: mmol,
                                                flags: flags, events: events))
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
