// LoopFollow
// AnalyticsBasalCheck.swift

import Foundation

/// One clock hour with no food, no manual bolus and no override: what Trio delivered against scheduled basal,
/// and how BG went. Trio closes any basal gap with temp basals and SMBs, so a flat BG says little on its own;
/// what Trio had to deliver to keep it there is the signal.
struct AnalyticsBasalSample: Equatable {
    let start: Date
    let hour: Int
    let isWeekend: Bool
    /// Hours from the last food entry or manual bolus to the start of this hour, capped at `cap`.
    let hoursSinceFood: Double
    let delivered: Double
    let scheduled: Double
    let meanBG: Double
    /// Last reading minus first reading in the hour, mg/dL.
    let drift: Double

    static let cap = 24.0
    var ratio: Double { scheduled > 0 ? delivered / scheduled : 1 }
}

/// The samples for one clock hour, summarized.
struct AnalyticsBasalHour: Identifiable, Equatable {
    var id: Int { hour }
    let hour: Int
    let days: Int
    /// Median of delivered ÷ scheduled.
    let ratio: Double
    /// Total delivered ÷ total scheduled, so long and short days weigh the same as insulin does.
    let pooledRatio: Double
    let medianBG: Double
    let medianDrift: Double
    /// Median insulin Trio delivered in the hour (U, so also U/h).
    let medianDelivered: Double

    /// Few days make a noisy median; the view shows these as not enough data.
    var isThin: Bool { days < AnalyticsBasalCheck.minimumDays }
}

enum AnalyticsBasalCheck {
    enum DayFilter: String, CaseIterable, Identifiable {
        case all = "All days"
        case weekdays = "Weekdays"
        case weekends = "Weekends"
        var id: String { rawValue }

        func includes(_ sample: AnalyticsBasalSample) -> Bool {
            switch self {
            case .all: return true
            case .weekdays: return !sample.isWeekend
            case .weekends: return sample.isWeekend
            }
        }
    }

    static let gapChoices = [3, 4, 5]
    static let defaultGap = 4
    /// An hour needs this many days to count.
    static let minimumDays = 4
    static let minimumReadings = 9
    static let highRatio = 1.25
    static let lowRatio = 0.75

    /// Every clean clock hour in the period.
    static func samples(_ c: AnalyticsEngine.Context) -> [AnalyticsBasalSample] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = c.data.timeZone

        let food = c.data.carbs.filter { $0.carbs > 0 || $0.fat > 0 || $0.protein > 0 }.map(\.date)
        let boluses = c.data.doses.filter { !$0.isAutomatic && $0.units > 0 }.map(\.date)
        let events = (food + boluses).map(\.timeIntervalSince1970).sorted()

        var samples: [AnalyticsBasalSample] = []
        var day = calendar.startOfDay(for: c.data.start)
        while day < c.data.end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            var from = day
            while from < next {
                // Stepping by an hour of real time keeps daylight saving days right.
                let to = from.addingTimeInterval(3600)
                defer { from = to }
                guard from >= c.data.start, to <= c.data.end else { continue }

                let lastIndex = AnalyticsEngine.Context.upperBound(events, to.timeIntervalSince1970) - 1
                let last = lastIndex >= 0 ? events[lastIndex] : nil
                if let last, last >= from.timeIntervalSince1970 { continue }
                let gap = last.map { min((from.timeIntervalSince1970 - $0) / 3600, AnalyticsBasalSample.cap) } ?? AnalyticsBasalSample.cap
                guard gap >= Double(gapChoices.min() ?? 0) else { continue }

                guard !c.data.overrides.contains(where: { $0.start < to && $0.end > from }) else { continue }
                let readings = c.readings(from: from, to: to)
                guard readings.count >= minimumReadings, let first = readings.first, let lastReading = readings.last else { continue }
                let scheduled = c.scheduledBasal(from: from, to: to)
                guard scheduled > 0 else { continue }

                samples.append(AnalyticsBasalSample(
                    start: from,
                    hour: c.hour(of: from),
                    isWeekend: calendar.isDateInWeekend(from),
                    hoursSinceFood: gap,
                    delivered: c.delivered(from: from, to: to),
                    scheduled: scheduled,
                    meanBG: Double(readings.map(\.sgv).reduce(0, +)) / Double(readings.count),
                    drift: Double(lastReading.sgv - first.sgv)
                ))
            }
            day = next
        }
        return samples
    }

    /// The samples at least `gap` hours after food on the chosen days, by clock hour.
    static func hours(_ samples: [AnalyticsBasalSample], gap: Int, days: DayFilter) -> [AnalyticsBasalHour] {
        let chosen = samples.filter { $0.hoursSinceFood >= Double(gap) && days.includes($0) }
        let groups = Dictionary(grouping: chosen, by: \.hour)
        return groups.keys.sorted().compactMap { hour in
            guard let group = groups[hour], !group.isEmpty,
                  let ratio = AnalyticsEngine.medianDouble(group.map(\.ratio)),
                  let bg = AnalyticsEngine.medianDouble(group.map(\.meanBG)),
                  let drift = AnalyticsEngine.medianDouble(group.map(\.drift))
            else { return nil }
            let scheduled = group.reduce(0) { $0 + $1.scheduled }
            return AnalyticsBasalHour(
                hour: hour,
                days: group.count,
                ratio: ratio,
                pooledRatio: scheduled > 0 ? group.reduce(0) { $0 + $1.delivered } / scheduled : 1,
                medianBG: bg,
                medianDrift: drift,
                medianDelivered: AnalyticsEngine.medianDouble(group.map(\.delivered)) ?? 0
            )
        }
    }

    /// What Trio did in an hour against scheduled basal.
    enum Verdict: Equatable {
        case more, aboutRight, less, noData
    }

    static func verdict(_ hour: AnalyticsBasalHour?) -> Verdict {
        guard let hour, !hour.isThin else { return .noData }
        if hour.ratio >= highRatio { return .more }
        if hour.ratio <= lowRatio { return .less }
        return .aboutRight
    }

    /// Consecutive hours with the same verdict.
    struct Block: Identifiable, Equatable {
        var id: Int { first }
        let first: Int
        /// The block's last hour, included.
        let last: Int
        let verdict: Verdict
        /// Median of the hours' delivered ÷ scheduled; nil without data.
        let ratio: Double?
        /// Median of the hours' median BG; nil without data.
        let medianBG: Double?
    }

    /// All 24 hours from 12 AM, grouped into blocks.
    static func blocks(_ hours: [AnalyticsBasalHour]) -> [Block] {
        var byHour: [Int: AnalyticsBasalHour] = [:]
        for hour in hours { byHour[hour.hour] = hour }

        var blocks: [Block] = []
        var group: [Int] = []
        var current: Verdict = .noData
        func close() {
            guard let first = group.first, let last = group.last else { return }
            let counted = group.compactMap { byHour[$0] }
            let hasData = current != .noData
            blocks.append(Block(
                first: first,
                last: last,
                verdict: current,
                ratio: hasData ? AnalyticsEngine.medianDouble(counted.map(\.ratio)) : nil,
                medianBG: hasData ? AnalyticsEngine.medianDouble(counted.map(\.medianBG)) : nil
            ))
            group = []
        }
        for hour in 0 ..< 24 {
            let next = Self.verdict(byHour[hour])
            if next != current { close() }
            current = next
            group.append(hour)
        }
        close()
        return blocks
    }
}
