// LoopFollow
// SensorChange.swift

// Fork-only: the moment Trio changed the Dexcom G6 sensor it loops from (openaps.cgmSensors.activeSince
// in its devicestatus). Two sensors on one person differ by a few mg/dL at best and by tens at worst,
// so the step from one to the other is not a change in glucose. Nothing works a delta out across it:
// not the number beside the reading, not the rate alarms, not a bolus calculation. Every reading
// before that moment is the old sensor's, every reading from it on the new one's. For the iPhone and
// the watch.

import Foundation

enum SensorChange {
    /// Shown in place of a delta where there is none.
    static let noDeltaText = "—"

    /// Whether the step from the reading at `previous` to the one at `newest` goes from one sensor to
    /// the other. Times in seconds since 1970.
    static func isBetween(_ previous: TimeInterval, _ newest: TimeInterval, changedAt: TimeInterval?) -> Bool {
        guard let changedAt else { return false }
        return previous < changedAt && newest >= changedAt
    }

    static func isBetween(_ previous: Date, _ newest: Date, changedAt: Date?) -> Bool {
        isBetween(previous.timeIntervalSince1970, newest.timeIntervalSince1970, changedAt: changedAt?.timeIntervalSince1970)
    }

    /// The readings of the sensor now in use: once the newest reading is the new sensor's, only those
    /// from the change on. `date` gives a reading's time.
    static func currentSensorReadings<Reading>(_ readings: [Reading], changedAt: Date?, date: (Reading) -> Date) -> [Reading] {
        guard let changedAt, let newest = readings.map(date).max(), newest >= changedAt else { return readings }
        return readings.filter { date($0) >= changedAt }
    }

    /// openaps.cgmSensors.activeSince of a devicestatus's `openaps`: nil when Trio never changed
    /// sensors, or reads another CGM.
    static func date(openaps: [String: Any]?) -> Date? {
        guard let sensors = openaps?["cgmSensors"] as? [String: Any] else { return nil }
        return isoDate(sensors["activeSince"])
    }

    /// An ISO 8601 date as Trio and Nightscout write it, with or without fractions of a second.
    static func isoDate(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return fractionalFormatter.date(from: text) ?? plainFormatter.date(from: text)
    }

    /// A date as Nightscout's `created_at` has it, to the second.
    static func isoText(_ date: Date) -> String {
        plainFormatter.string(from: date)
    }

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainFormatter = ISO8601DateFormatter()
}
