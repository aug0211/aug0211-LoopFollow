// LoopFollow
// TrioSensors.swift

// Fork-only: the Dexcom G6 sensors Trio reads. With two transmitters Trio loops from one and reads the
// other as its secondary sensor. Its devicestatus says which is which (openaps.cgmSensors), the
// swap_sensor command changes them over, and Trio's reply to it carries the two sensors after the
// command. Trio writes the Nightscout note for a swap itself.
//
// The secondary sensor's fields are secondary, secondaryReady, secondaryGlucose and secondaryDate. A
// Trio build from before they were renamed says backup, backupReady, backupGlucose and backupDate:
// those are still read, so either build can be on the looping phone.

import Foundation

/// openaps.cgmSensors of a Trio devicestatus. Trio leaves the object out for any CGM but a Dexcom G6 it
/// reads itself: without it the swap is not available.
struct TrioSensors: Codable, Equatable {
    /// Transmitter ID of the sensor Trio loops from.
    let active: String
    /// When it took over from the other sensor; nil when it never did. Every reading before it is the
    /// other sensor's.
    var activeSince: Date?
    /// When its sensor session started, for the sensor's age; nil with no session. Nightscout's newest
    /// Sensor Start is the other sensor's after a swap back.
    var activeSessionStart: Date?
    /// Transmitter ID of the secondary sensor, the one Trio reads besides the one it loops from; nil
    /// when Trio reads one sensor.
    var secondary: String?
    /// Whether the secondary sensor has a current reading. Trio refuses the swap without one.
    var secondaryReady = false
    /// The secondary sensor's last reading, in mg/dL, and its time; nil without a current reading.
    var secondaryGlucose: Int?
    var secondaryDate: Date?
}

extension TrioSensors {
    /// Reads the object as Trio uploads it; nil when it is absent or names no transmitter to loop from.
    init?(json: Any?) {
        guard let object = json as? [String: Any], let active = Self.transmitterID(object["active"]) else { return nil }
        // A secondary sensor that is the active transmitter is none.
        guard let secondary = Self.transmitterID(Self.field(object, "secondary", before: "backup")),
              !Self.same(secondary, active)
        else {
            self.init(
                active: active,
                activeSince: Self.date(object["activeSince"]),
                activeSessionStart: Self.date(object["activeSessionStart"])
            )
            return
        }
        var glucose: Int?
        if let value = Self.field(object, "secondaryGlucose", before: "backupGlucose") as? Double, value > 0 {
            glucose = Int(value.rounded())
        }
        self.init(
            active: active,
            activeSince: Self.date(object["activeSince"]),
            activeSessionStart: Self.date(object["activeSessionStart"]),
            secondary: secondary,
            secondaryReady: Self.field(object, "secondaryReady", before: "backupReady") as? Bool ?? false,
            secondaryGlucose: glucose,
            secondaryDate: Self.date(Self.field(object, "secondaryDate", before: "backupDate"))
        )
    }

    /// The value of the field `name`, or of the field it was called `before` in an older Trio build.
    static func field(_ object: [String: Any], _ name: String, before: String) -> Any? {
        if let value = object[name], !(value is NSNull) { return value }
        return object[before]
    }

    /// A transmitter ID as written, without the space around it; nil when there is none.
    static func transmitterID(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// Transmitter IDs are the same whatever their case, as Trio compares them.
    static func same(_ one: String?, _ other: String?) -> Bool {
        guard let one, let other else { return one == nil && other == nil }
        return one.caseInsensitiveCompare(other) == .orderedSame
    }

    /// An ISO 8601 date as Trio and Nightscout write it, with or without fractions of a second.
    static func date(_ value: Any?) -> Date? {
        SensorChange.isoDate(value)
    }
}

/// What the latest Trio devicestatus says about its sensors, and when Trio uploaded it. Kept across
/// launches, so the CGM Sensors screen has the last known state before the first devicestatus is read.
struct TrioSensorsReport: Codable, Equatable {
    /// Nil when the devicestatus has no cgmSensors: another CGM, or a Trio that does not say.
    let sensors: TrioSensors?
    /// When the devicestatus was uploaded; nil when its time is unreadable.
    let at: Date?
}

/// Trio's reply to a swap_sensor command: `sensors` is how things stand after it, on a success and on a
/// refusal alike, and `message` says in Trio's words what it did or why it refused.
struct SensorSwapReply: Equatable {
    /// The two sensors after the command.
    struct Sensors: Equatable {
        let active: String
        /// Transmitter ID of the secondary sensor; nil when Trio reads one sensor.
        let secondary: String?
        /// Whether this command changed the sensor Trio loops from.
        let swapped: Bool
    }

    let commandID: String
    let success: Bool
    let message: String?
    let sensors: Sensors?
    /// When Trio sent the reply, by its own clock; nil when the reply does not say.
    var at: Date?
}

extension SensorSwapReply.Sensors {
    init?(json: Any?) {
        guard let object = json as? [String: Any], let active = TrioSensors.transmitterID(object["active"]) else { return nil }
        let secondary = TrioSensors.transmitterID(TrioSensors.field(object, "secondary", before: "backup"))
        self.init(
            active: active,
            secondary: TrioSensors.same(secondary, active) ? nil : secondary,
            swapped: object["swapped"] as? Bool ?? false
        )
    }
}

extension SensorSwapReply {
    /// Trio's reply push to a swap_sensor command; nil for any other push.
    init?(userInfo: [AnyHashable: Any]) {
        guard userInfo["command_type"] as? String == TRCCommandType.swapSensor.rawValue,
              let commandID = userInfo["command_id"] as? String, !commandID.isEmpty,
              let status = userInfo["command_status"] as? String
        else { return nil }
        let alert = (userInfo["aps"] as? [String: Any])?["alert"]
        let text = (alert as? [String: Any])?["body"] as? String ?? alert as? String
        let body = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        var sentAt: Date?
        if let seconds = userInfo["timestamp"] as? Double, seconds > 0 { sentAt = Date(timeIntervalSince1970: seconds) }
        self.init(
            commandID: commandID,
            success: status == "success",
            message: body?.isEmpty == false ? body : nil,
            sensors: Sensors(json: userInfo["sensors"]),
            at: sentAt
        )
    }
}
