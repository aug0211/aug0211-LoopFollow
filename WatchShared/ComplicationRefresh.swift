// LoopFollow
// ComplicationRefresh.swift

import Foundation

/// When the BG complication reloads. A reload its timeline asks for, and one the watch app asks
/// for from the background, spends the complication's daily budget, so reloads are timed to the
/// readings and skipped when the complication already shows the newest one.
enum ComplicationRefresh {
    private static let readingInterval: TimeInterval = 5 * 60
    /// After a reading is due, how long until the complication reloads to fetch it.
    private static let uploadLag: TimeInterval = 20
    /// The same while LoopFollow Hub pushes each new reading: the reload is then only the
    /// fallback for a push watchOS did not deliver.
    private static let hubPushLag: TimeInterval = 120

    private static let shownKey = "complicationShownBG"
    private static let hubPushesKey = "hubWatchPush"

    private static var appGroup: UserDefaults? {
        UserDefaults(suiteName: AppGroupID.current())
    }

    /// When the complication's timeline asks to be reloaded: just after the next reading is due
    /// on Nightscout, on the 5-minute cadence of the readings, and never more than one cadence
    /// away. With no reading known, in 5 minutes.
    static func reloadDate(after bgTimestamp: Date?, now: Date, hubPushes: Bool) -> Date {
        guard let bgTimestamp else { return now.addingTimeInterval(readingInterval) }
        let lag = hubPushes ? hubPushLag : uploadLag
        var next = bgTimestamp.addingTimeInterval(readingInterval + lag)
        let earliest = now.addingTimeInterval(10)
        if next < earliest {
            // The reading is late or missing: try again when the one after it is due.
            next = next.addingTimeInterval(ceil(earliest.timeIntervalSince(next) / readingInterval) * readingInterval)
        }
        return min(next, now.addingTimeInterval(readingInterval + lag))
    }

    /// LoopFollow Hub pushes this watch's complication each new reading, as the iPhone last said.
    static var hubPushes: Bool {
        get { appGroup?.bool(forKey: hubPushesKey) ?? false }
        set { appGroup?.set(newValue, forKey: hubPushesKey) }
    }

    /// The time of the reading the complication last showed.
    static var shownReading: Date? {
        get {
            guard let seconds = appGroup?.object(forKey: shownKey) as? Double else { return nil }
            return Date(timeIntervalSince1970: seconds)
        }
        set {
            if let newValue {
                appGroup?.set(newValue.timeIntervalSince1970, forKey: shownKey)
            } else {
                appGroup?.removeObject(forKey: shownKey)
            }
        }
    }

    /// A reload would show the complication a reading it has not shown yet.
    static func isNew(_ reading: Date?) -> Bool {
        guard let reading else { return false }
        guard let shown = shownReading else { return true }
        return reading > shown
    }
}
