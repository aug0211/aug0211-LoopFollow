// LoopFollow
// TrioSmoothing.swift

// Fork-only: Trio's smoothed BG, exactly as Trio uploads it. Trio uploads each reading raw to
// Nightscout, and with each loop the BG its algorithm ran on, which is smoothed while Trio's Smooth
// Glucose Value is on. LoopFollow smooths nothing: it pairs each loop with the reading it ran on,
// tells from the pairs whether Trio smooths, and while it does shows Trio's values instead of the
// raw readings.

import Foundation

enum TrioSmoothing {
    struct Reading {
        /// Seconds since 1970.
        var date: TimeInterval
        var sgv: Int
        /// A finger stick: Trio runs on its own value.
        var isManual = false
    }

    struct Loop {
        /// When the loop ran, seconds since 1970.
        var date: TimeInterval
        /// The BG it ran on, mg/dL, as Trio uploaded it.
        var bg: Double
    }

    /// Trio keeps one reading in 3.5 minutes, and loops 5 to 20 seconds after each.
    static let readingGap: TimeInterval = 3.5 * 60
    /// How long the newest reading waits for Trio to loop on it before it shows raw: longer, Trio
    /// is not looping.
    static let loopWait: TimeInterval = 120

    // MARK: - Trio's values

    /// The BG of the latest loop that ran on each reading, in the order given: nil for a finger
    /// stick and for a reading no loop ran on. A loop runs on the newest sensor reading before it,
    /// within 6 minutes, unless a finger stick came between.
    static func loopValues(readings: [Reading], loops: [Loop]) -> [Double?] {
        var values = [Double?](repeating: nil, count: readings.count)
        for (index, bg) in pairs(readings: readings, loops: loops) {
            values[index] = bg
        }
        return values
    }

    /// The readings as Trio ran on them, in the order given: Trio's value and arrow where a loop
    /// ran on the reading, else the raw value. Nil for a reading to leave out: the newest one while
    /// Trio has yet to loop on it (for `loopWait`), so Trio's latest stays shown, and one Trio
    /// passed over for a reading it looped on less than 3.5 minutes later. The arrow is
    /// Nightscout's for the slope from the reading shown before.
    static func shown(readings: [Reading], loops: [Loop], now: Date = Date()) -> [(sgv: Int, direction: String?)?] {
        let values = loopValues(readings: readings, loops: loops)
        let sensor = readings.indices.filter { !readings[$0].isManual }.sorted { readings[$0].date < readings[$1].date }
        let looped = sensor.filter { values[$0] != nil }.map { readings[$0].date }
        var result: [(sgv: Int, direction: String?)?] = readings.map { reading -> (sgv: Int, direction: String?)? in
            (sgv: reading.sgv, direction: nil)
        }
        var previous: Reading?
        for (position, index) in sensor.enumerated() {
            let reading = readings[index]
            if values[index] == nil {
                let passedOver = looped.contains { $0 > reading.date && $0 - reading.date < readingGap }
                let waiting = position == sensor.count - 1 && !looped.isEmpty
                    && now.timeIntervalSince1970 - reading.date < loopWait
                if passedOver || waiting {
                    result[index] = nil
                    continue
                }
            }
            var shownReading = reading
            shownReading.sgv = values[index].map { Int($0.rounded()) } ?? reading.sgv
            result[index] = (shownReading.sgv, previous.flatMap { direction(from: $0, to: shownReading) })
            previous = shownReading
        }
        return result
    }

    /// Each reading a loop ran on, by index, with the BG of the latest such loop.
    private static func pairs(readings: [Reading], loops: [Loop]) -> [Int: Double] {
        let sensor = readings.indices.filter { !readings[$0].isManual }.sorted { readings[$0].date < readings[$1].date }
        let manual = readings.filter(\.isManual).map(\.date)
        var result: [Int: Double] = [:]
        for loop in loops.sorted(by: { $0.date < $1.date }) {
            guard let index = sensor.last(where: { readings[$0].date <= loop.date + 5 }),
                  loop.date - readings[index].date < 6 * 60,
                  !manual.contains(where: { $0 > readings[index].date && $0 <= loop.date + 5 })
            else { continue }
            result[index] = loop.bg
        }
        return result
    }

    /// The newest reading as Trio ran on it, its arrow, and its change from the reading shown
    /// before it; nil without readings to show.
    static func newest(readings: [Reading], loops: [Loop], now: Date = Date())
        -> (reading: Reading, direction: String?, delta: Int?)?
    {
        let values = shown(readings: readings, loops: loops, now: now)
        let present = readings.indices
            .compactMap { index -> (reading: Reading, value: (sgv: Int, direction: String?))? in
                values[index].map { (readings[index], $0) }
            }
            .sorted { $0.reading.date > $1.reading.date }
        guard let first = present.first else { return nil }
        var reading = first.reading
        reading.sgv = first.value.sgv
        let delta = present.dropFirst().first.map { first.value.sgv - $0.value.sgv }
        return (reading, first.value.direction, delta)
    }

    // MARK: - Nightscout

    /// The query for Trio's latest loop records in Nightscout's devicestatus, for the watch, which
    /// reads Nightscout itself.
    static func loopQuery(count: Int) -> [URLQueryItem] {
        [URLQueryItem(name: "count", value: String(count)), URLQueryItem(name: "find[openaps][$exists]", value: "true")]
    }

    /// Trio's loops in a devicestatus response: when each ran and the BG it uploaded.
    static func loops(fromDeviceStatus data: Data) -> [Loop] {
        guard let records = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return records.compactMap { record -> Loop? in
            guard record["device"] as? String == "Trio",
                  let openAPS = record["openaps"] as? [String: Any],
                  let determination = openAPS["suggested"] as? [String: Any] ?? openAPS["enacted"] as? [String: Any],
                  let bg = (determination["bg"] as? NSNumber)?.doubleValue, bg > 0,
                  let date = [determination["deliverAt"], determination["timestamp"], record["created_at"]]
                  .compactMap({ ($0 as? String).flatMap(parseDate) }).first
            else { return nil }
            return Loop(date: date.timeIntervalSince1970, bg: bg)
        }
    }

    private static func parseDate(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    // MARK: - Arrow

    /// Nightscout's arrow for a slope between two readings, in mg/dL per minute; nil across
    /// more than 15 minutes.
    static func direction(from older: Reading, to newer: Reading) -> String? {
        let minutes = (newer.date - older.date) / 60
        guard minutes > 0, minutes <= 15 else { return nil }
        let slope = Double(newer.sgv - older.sgv) / minutes
        switch slope {
        case ...(-3.5): return "DoubleDown"
        case ...(-2): return "SingleDown"
        case ...(-1): return "FortyFiveDown"
        case ...1: return "Flat"
        case ...2: return "FortyFiveUp"
        case ...3.5: return "SingleUp"
        default: return "DoubleUp"
        }
    }

    // MARK: - Telling that Trio smooths

    /// Whether Trio's loops ran on smoothed values, from the two values Trio uploads for each
    /// reading: on when 3 or more of its last 12 loops ran on a value other than the reading's,
    /// off when its last 8 all ran on it, or at most 1 of 12 did not; nil while that is not clear
    /// yet. Loops older than 2 hours count for nothing. A reading can differ by a point now and
    /// then without smoothing, when Nightscout keeps another uploader's copy of it.
    static func smoothing(loops: [Loop], readings: [Reading], now: Date = Date()) -> Bool? {
        let since = now.timeIntervalSince1970 - 2 * 3600
        let matched = pairs(readings: readings, loops: loops.filter { $0.date >= since })
            .sorted { readings[$0.key].date < readings[$1.key].date }
            .suffix(12)
            .map { Int($0.value.rounded()) == readings[$0.key].sgv }
        let differ = matched.filter { !$0 }.count
        if differ >= 3 { return true }
        if matched.count >= 8, !matched.suffix(8).contains(false) { return false }
        if matched.count >= 12, differ <= 1 { return false }
        return nil
    }
}
