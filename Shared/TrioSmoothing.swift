// LoopFollow
// TrioSmoothing.swift

// Fork-only: Trio's glucose smoothing, ported line for line from Trio's
// FetchGlucoseManager.applyExponentialSmoothingAndStore with the same settings and the same
// Decimal literals, so iOS does the same arithmetic. Trio uploads its readings raw; while its
// smoothing is on, each loop's BG in Nightscout is the smoothed value its algorithm ran on.
// LoopFollow tells the two apart to know when Trio smooths, and then shows what Trio sees.

import Foundation

enum TrioSmoothing {
    struct Reading {
        /// Seconds since 1970.
        var date: TimeInterval
        var sgv: Int
        /// A finger stick: never smoothed, as in Trio.
        var isManual = false
    }

    // MARK: - Smoothing

    /// Trio's readings are at least this far apart; a closer one is dropped as it arrives.
    static let filterTime: TimeInterval = 3.5 * 60

    /// Each reading's smoothed value, in the order given. Sensor readings within 3.5 minutes
    /// after a kept one take its value; finger sticks keep their own.
    static func smoothed(_ readings: [Reading]) -> [Int] {
        var result = readings.map(\.sgv)
        let order = readings.indices.filter { !readings[$0].isManual }.sorted { readings[$0].date < readings[$1].date }
        var kept: [Int] = []
        var follows: [Int: Int] = [:]
        for index in order {
            if let last = kept.last, readings[index].date - filterTime <= readings[last].date {
                follows[index] = last
                continue
            }
            kept.append(index)
        }
        let values = smoothedInOrder(kept.map { readings[$0] })
        for (position, index) in kept.enumerated() {
            result[index] = values[position]
        }
        for (index, keptIndex) in follows {
            result[index] = result[keptIndex]
        }
        return result
    }

    /// Smoothed values of sensor readings oldest first, as Trio stores them: each run of
    /// readings without a gap of 12 minutes or more, or an xDrip error value of 38, is smoothed
    /// from its start; a run of fewer than 4 keeps its raw values, at least 39. Each value
    /// depends only on the readings before it, as each run in Trio smooths up to the newest.
    static func smoothedInOrder(_ data: [Reading]) -> [Int] {
        guard !data.isEmpty else { return [] }
        var result = data.map(\.sgv)
        var start = 0
        for index in 1 ... data.count {
            let ends = index == data.count
                || Int(((data[index].date - data[index - 1].date) / 60.0).rounded()) >= maximumAllowedGapMinutes
                || data[index].sgv == xDripErrorGlucose
            guard ends else { continue }
            smoothRun(data, from: start, to: index, into: &result)
            // A 38 is no reading for smoothing; the run after it starts past it.
            if index < data.count, data[index].sgv == xDripErrorGlucose {
                start = index + 1
            } else {
                start = index
            }
        }
        return result
    }

    private static let minimumWindowSize = 4
    private static let maximumAllowedGapMinutes = 12
    private static let xDripErrorGlucose = 38
    private static let minimumSmoothedGlucose: Decimal = 39
    private static let firstOrderWeight: Decimal = 0.4
    private static let firstOrderAlpha: Decimal = 0.5
    private static let secondOrderAlpha: Decimal = 0.4
    private static let secondOrderBeta: Decimal = 1.0

    private static func smoothRun(_ data: [Reading], from start: Int, to end: Int, into result: inout [Int]) {
        guard start < end else { return }
        let window = Array(data[start ..< end])
        guard window.count >= minimumWindowSize else {
            for (offset, reading) in window.enumerated() {
                result[start + offset] = intValue(max(Decimal(reading.sgv), minimumSmoothedGlucose))
            }
            return
        }

        // ---- 1st order smoothing ----
        var firstOrderSmoothed: [Decimal] = []
        firstOrderSmoothed.reserveCapacity(window.count)
        var firstOrderCurrent = Decimal(window[0].sgv)
        firstOrderSmoothed.append(firstOrderCurrent)
        for sample in window.dropFirst() {
            let raw = Decimal(sample.sgv)
            firstOrderCurrent = firstOrderCurrent + firstOrderAlpha * (raw - firstOrderCurrent)
            firstOrderSmoothed.append(firstOrderCurrent)
        }

        // ---- 2nd order smoothing ----
        var secondOrderSmoothed: [Decimal] = []
        secondOrderSmoothed.reserveCapacity(window.count)
        var previousSecondOrderSmoothed = Decimal(window[0].sgv)
        var previousSecondOrderDelta = Decimal(window[1].sgv - window[0].sgv)
        secondOrderSmoothed.append(previousSecondOrderSmoothed)
        for sample in window.dropFirst() {
            let raw = Decimal(sample.sgv)
            let nextSmoothed = secondOrderAlpha * raw
                + (1 - secondOrderAlpha) * (previousSecondOrderSmoothed + previousSecondOrderDelta)
            let nextDelta = secondOrderBeta * (nextSmoothed - previousSecondOrderSmoothed)
                + (1 - secondOrderBeta) * previousSecondOrderDelta
            previousSecondOrderSmoothed = nextSmoothed
            previousSecondOrderDelta = nextDelta
            secondOrderSmoothed.append(nextSmoothed)
        }

        // ---- Weighted blend ----
        for (offset, pair) in zip(firstOrderSmoothed, secondOrderSmoothed).enumerated() {
            let blended = firstOrderWeight * pair.0 + (1 - firstOrderWeight) * pair.1
            result[start + offset] = intValue(max(rounded(blended), minimumSmoothedGlucose))
        }
    }

    /// The nearest whole number, halves away from zero, as Trio's `rounded(toPlaces: 0)`.
    private static func rounded(_ value: Decimal) -> Decimal {
        var value = value
        var result = Decimal()
        NSDecimalRound(&result, &value, 0, .plain)
        return result
    }

    private static func intValue(_ value: Decimal) -> Int {
        NSDecimalNumber(decimal: value).intValue
    }

    /// Each reading's smoothed value and Nightscout arrow, in the order given: the arrow from the
    /// sensor reading before. One within 3.5 minutes of the one before shares its value and arrow;
    /// finger sticks keep their value and get no arrow.
    static func smoothedWithArrows(_ readings: [Reading]) -> [(sgv: Int, direction: String?)] {
        let values = smoothed(readings)
        var arrows = [String?](repeating: nil, count: readings.count)
        var lastKept: Reading?
        var lastArrow: String?
        for index in readings.indices.sorted(by: { readings[$0].date < readings[$1].date }) where !readings[index].isManual {
            var reading = readings[index]
            reading.sgv = values[index]
            if let kept = lastKept, reading.date - kept.date <= filterTime {
                arrows[index] = lastArrow
            } else {
                lastArrow = lastKept.flatMap { direction(from: $0, to: reading) }
                arrows[index] = lastArrow
                lastKept = reading
            }
        }
        return zip(values, arrows).map { (sgv: $0, direction: $1) }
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

    struct Loop {
        /// When the loop ran, seconds since 1970.
        var date: TimeInterval
        /// The BG it ran on, mg/dL.
        var bg: Double
    }

    /// Whether Trio's loops ran on smoothed values: on when 3 or more of its last 12 loops ran
    /// on a value other than the reading they ran after, off when its last 8 all ran on it, or
    /// at most 1 of 12 did not; nil while that is not clear yet. Loops older than 2 hours, and
    /// loops after a finger stick, count for nothing. A reading can differ by a point now and
    /// then without smoothing, when Nightscout keeps another uploader's copy of it.
    static func smoothing(loops: [Loop], readings: [Reading], now: Date = Date()) -> Bool? {
        let sensor = readings.filter { !$0.isManual }.sorted { $0.date < $1.date }
        guard !sensor.isEmpty else { return nil }
        let since = now.timeIntervalSince1970 - 2 * 3600
        // The latest loop on each reading: whether it ran on that reading's raw value.
        var byReading: [TimeInterval: Bool] = [:]
        for loop in loops.sorted(by: { $0.date < $1.date }) where loop.date >= since {
            guard let reading = sensor.last(where: { $0.date <= loop.date + 5 }),
                  loop.date - reading.date < 6 * 60,
                  !readings.contains(where: { $0.isManual && $0.date > reading.date && $0.date <= loop.date + 5 })
            else { continue }
            byReading[reading.date] = Int(loop.bg.rounded()) == reading.sgv
        }
        let matched = byReading.sorted { $0.key < $1.key }.suffix(12).map { $0.value }
        let differ = matched.filter { !$0 }.count
        if differ >= 3 { return true }
        if matched.count >= 8, !matched.suffix(8).contains(false) { return false }
        if matched.count >= 12, differ <= 1 { return false }
        return nil
    }
}
