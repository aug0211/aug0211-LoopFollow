// LoopFollow
// AnalyticsCalibration.swift

import Foundation

/// When it was a good time to calibrate the CGM over a period, by the same checks the Calibration
/// Opportunity alarm makes (CGMCalibrationCheck.opportunity), and what was in the way otherwise.
struct AnalyticsCalibrationReport: Equatable {
    /// A stretch in which every check was clear.
    struct Window: Identifiable, Equatable {
        var id: Date { start }
        let start: Date
        var end: Date
        /// The CGM reading it started at, mg/dL.
        let glucose: Int

        var minutes: Double { end.timeIntervalSince(start) / 60 }
    }

    /// What was in the way, and in what share of the checks.
    struct Blocker: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let share: Double
    }

    let start: Date
    let end: Date
    /// How long glucose must have been steady: the alarm's Steady For.
    let steadyMinutes: Int
    /// How many readings were checked.
    let checks: Int
    /// Whether Nightscout still had any of Trio's loops over the period: a site may clear them out.
    let hasLoops: Bool
    /// Oldest first.
    let windows: [Window]
    /// Minutes a day, on average, that were a good time, by hour of the day.
    let minutesByHour: [Double]
    /// Most common first.
    let blockers: [Blocker]
    /// Calibrations sent from this phone that may have applied, and how many of them at a good time.
    let calibrations: Int
    let calibrationsAtGoodTimes: Int
    let timeZone: TimeZone

    var days: Double { max(end.timeIntervalSince(start) / 86400, 1) }
    var windowsPerDay: Double { Double(windows.count) / days }
    var typicalMinutes: Double? { AnalyticsEngine.medianDouble(windows.map(\.minutes)) }

    /// The `length` hours in a row with the most good minutes, by their first hour; nil without any.
    func bestHours(_ length: Int = 4) -> Int? {
        guard minutesByHour.count == 24, minutesByHour.contains(where: { $0 > 0 }) else { return nil }
        var best = 0
        var most = 0.0
        for first in 0 ..< 24 {
            var total = 0.0
            for hour in first ..< first + length { total += minutesByHour[hour % 24] }
            if total > most {
                best = first
                most = total
            }
        }
        return best
    }

    /// "1–5 AM", "10 PM–2 AM".
    static func hoursText(from first: Int, length: Int = 4) -> String {
        let start = AnalyticsEngine.hourText(first)
        let end = AnalyticsEngine.hourText(first + length)
        guard start.suffix(2) == end.suffix(2) else { return "\(start)–\(end)" }
        return "\(start.dropLast(3))–\(end)"
    }
}

/// What the checks need from Nightscout besides the readings, over the period.
struct AnalyticsCalibrationEvents {
    struct Preset {
        let preset: CGMCalibrationCheck.Preset
        let end: Date
    }

    var carbs: [CGMCalibrationInputs.Carb] = []
    var presets: [Preset] = []
    var exercise: [(start: Date, end: Date)] = []
    var sensorStarts: [Date] = []

    init() {}

    /// From treatments as Nightscout returns them, read as the app reads its latest download.
    init(treatments: [[String: Any]]) {
        let entries = treatments.map { $0.mapValues { $0 as AnyObject } }
        func of(_ types: String...) -> [[String: AnyObject]] {
            entries.filter { types.contains($0["eventType"] as? String ?? "") }
        }
        carbs = CGMCalibrationInputs.carbs(from: of("Meal Bolus", "Carb Correction")).sorted { $0.at < $1.at }
        exercise = CGMCalibrationInputs.exercise(from: of("Exercise"))
        sensorStarts = of("Sensor Start").compactMap { NightscoutUtils.treatmentDate(from: $0) }.sorted()
        presets = Self.presets(of("Exercise", "Temporary Override"), kind: "Override")
            + Self.presets(of("Temporary Target"), kind: "Temp target")
    }

    /// Each one runs until its end, or the start of the next one of its kind. A duration of 0 ends the
    /// one before it.
    private static func presets(_ entries: [[String: AnyObject]], kind: String) -> [Preset] {
        let list = entries
            .compactMap { entry -> (start: Date, minutes: Double, name: String)? in
                guard let start = NightscoutUtils.treatmentDate(from: entry) else { return nil }
                return (start: start, minutes: AnalyticsLoader.number(entry["duration"]) ?? 5,
                        name: entry["notes"] as? String ?? entry["reason"] as? String ?? "")
            }
            .sorted { $0.start < $1.start }
        return list.indices.filter { list[$0].minutes > 0 }.map { index in
            let item = list[index]
            let next = index + 1 < list.count ? list[index + 1].start : Date.distantFuture
            return Preset(preset: CGMCalibrationCheck.Preset(kind: kind, name: item.name, start: item.start),
                          end: min(item.start.addingTimeInterval(item.minutes * 60), next))
        }
    }
}

enum AnalyticsCalibration {
    /// Longest stretch looked at, the newest part of a longer period: Trio's records are large.
    static let maximumDays = 28.0
    /// A good time goes on over one check that was not, a reading that jumped by itself.
    static let mergeGap: TimeInterval = 11 * 60
    /// A check is made this long after its reading, when the hub has it.
    private static let checkDelay: TimeInterval = 60
    /// Readings before each one the checks read: the longest Steady For, and the stretches before it.
    private static let lookback: TimeInterval = 2.5 * 3600
    private static let readingStep: TimeInterval = 5 * 60

    /// `readings`, `loops` and the events may start before `start`, and should, by a few hours.
    /// `calibrations` are when those sent from this phone were measured.
    static func report(
        readings: [AnalyticsReading], loops: [CGMCalibrationInputs.Loop], events: AnalyticsCalibrationEvents,
        calibrations: [Date], start: Date, end: Date, steadyMinutes: Int, profileISF: Double?, timeZone: TimeZone
    ) -> AnalyticsCalibrationReport {
        let all = readings.sorted { $0.date < $1.date }
            .map { CGMCalibrationCheck.Reading(at: $0.date, mgdl: Double($0.raw ?? $0.sgv), direction: $0.direction) }
        let loops = loops.sorted { $0.at < $1.at }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        var windows: [AnalyticsCalibrationReport.Window] = []
        var goodSeconds = [Double](repeating: 0, count: 24)
        var blocked: [String: Int] = [:]
        var checks = 0
        var first = 0
        var nextLoop = 0

        for index in all.indices where all[index].at >= start && all[index].at <= end {
            let reading = all[index]
            let now = reading.at.addingTimeInterval(checkDelay)
            while all[first].at < reading.at.addingTimeInterval(-lookback) { first += 1 }
            while nextLoop < loops.count, loops[nextLoop].at <= now { nextLoop += 1 }

            let carbsFrom = now.addingTimeInterval(-2 * 3600)
            let carbs = events.carbs.filter { $0.at >= carbsFrom && $0.at <= now }
            let running = events.presets.filter { $0.preset.start <= now && now < $0.end }
            let sensorStart = events.sensorStarts.last { $0 <= now }
            let exercising = events.exercise.contains { $0.start <= now && now < $0.end }
            let check = CGMCalibrationCheck(
                readings: Array(all[first ... index]), loop: nextLoop > 0 ? loops[nextLoop - 1] : nil,
                carbs: carbs, presets: running.map(\.preset), sensorStart: sensorStart,
                profileISF: profileISF, mmol: false, exerciseTreatment: exercising
            )
            let result = check.opportunity(now: now, steadyMinutes: steadyMinutes, quiet: 0, lastCalibration: nil)
            checks += 1
            guard result.isOpportunity else {
                for blocker in result.blockers { blocked[blocker, default: 0] += 1 }
                continue
            }
            let next = index + 1 < all.count ? all[index + 1].at : Date.distantFuture
            let until = min(next, reading.at.addingTimeInterval(readingStep))
            goodSeconds[calendar.component(.hour, from: reading.at)] += until.timeIntervalSince(reading.at)
            if let last = windows.last, reading.at.timeIntervalSince(last.end) <= mergeGap - readingStep {
                windows[windows.count - 1].end = until
            } else {
                windows.append(AnalyticsCalibrationReport.Window(start: reading.at, end: until, glucose: Int(reading.mgdl.rounded())))
            }
        }

        let sent = calibrations.filter { $0 >= start && $0 <= end }
        var sentAtGoodTimes = 0
        for at in sent {
            let after = at.addingTimeInterval(readingStep)
            let before = at.addingTimeInterval(-readingStep)
            if windows.contains(where: { $0.start <= after && $0.end >= before }) { sentAtGoodTimes += 1 }
        }

        // Spelled out: as one chain, the compiler gives up on it.
        let total = Double(max(checks, 1))
        var blockers: [AnalyticsCalibrationReport.Blocker] = []
        for (name, count) in blocked {
            blockers.append(AnalyticsCalibrationReport.Blocker(name: name, share: Double(count) / total))
        }
        blockers.sort { a, b in
            if a.share == b.share { return a.name < b.name }
            return a.share > b.share
        }

        let days: Double = max(end.timeIntervalSince(start) / 86400, 1)
        let minutesByHour: [Double] = goodSeconds.map { seconds in seconds / 60 / days }
        return AnalyticsCalibrationReport(
            start: start, end: end, steadyMinutes: steadyMinutes, checks: checks, hasLoops: !loops.isEmpty, windows: windows,
            minutesByHour: minutesByHour, blockers: blockers,
            calibrations: sent.count, calibrationsAtGoodTimes: sentAtGoodTimes, timeZone: timeZone
        )
    }
}

extension AnalyticsLoader {
    /// Trio's loops over a period, read a few days at a time: each day is about 2 MB of
    /// devicestatus, of which the checks need a few numbers per loop.
    static func calibrationLoops(from: Date, to: Date) async throws -> [CGMCalibrationInputs.Loop] {
        let days = chunks(from: from, to: to, length: 86400)
        return try await withThrowingTaskGroup(of: [CGMCalibrationInputs.Loop].self) { group in
            var remaining = days.makeIterator()
            for _ in 0 ..< 3 {
                if let day = remaining.next() { group.addTask { try await loops(in: day) } }
            }
            var all: [CGMCalibrationInputs.Loop] = []
            while let part = try await group.next() {
                all += part
                if let day = remaining.next() { group.addTask { try await loops(in: day) } }
            }
            return all
        }
    }

    private static func loops(in chunk: Chunk) async throws -> [CGMCalibrationInputs.Loop] {
        let records = try await fetch(path: "/api/v1/devicestatus.json", query: [
            "find[created_at][$gte]": isoFormatter.string(from: chunk.from),
            "find[created_at][$lt]": isoFormatter.string(from: chunk.to),
            "count": "2000",
        ])
        return records.compactMap { record in
            guard let openaps = record["openaps"] as? [String: AnyObject],
                  let loop = CGMCalibrationInputs.loop(from: openaps, date: NightscoutValues.date)
            else { return nil }
            // The checks read the forecast's first 30 minutes.
            return CGMCalibrationInputs.Loop(at: loop.at, activity: loop.activity, isf: loop.isf, forecastName: loop.forecastName,
                                             forecast: Array(loop.forecast.prefix(7)))
        }
    }
}
