// LoopFollow
// AnalyticsIdeas.swift

import Foundation

/// An idea to talk over with the care team, drawn from a report: what it is,
/// what it's based on, and a picture of the data behind it. Never a dosing
/// recommendation, and nothing here changes settings.
struct AnalyticsIdea: Identifiable {
    enum Topic: String {
        case basal, settings, habits, pattern, trend

        var title: String {
            switch self {
            case .basal: return "Basal"
            case .settings: return "Settings"
            case .habits: return "How changes are made"
            case .pattern: return "Pattern"
            case .trend: return "Trend"
            }
        }
    }

    enum Visual {
        /// Scheduled basal now against what Trio typically delivered, by overnight hour.
        case overnight(hours: [OvernightHour], highlighted: ClosedRange<Int>)
        /// Steady stretches at different values, best one starred, most recent marked.
        case stretches([AnalyticsSettingsHistory.Stretch], recent: Date, unit: String)
        /// One time of day's values over the period, with returns to an earlier value marked.
        case steps([AnalyticsSettingsHistory.Point], returns: [AnalyticsSettingsHistory.Point], unit: String)
        /// Time in range over the period, with editing sittings marked.
        case trend([AnalyticsSettingsHistory.Week], sittings: [Date])
        /// The BG curves behind a pattern.
        case curves(AnalyticsFinding)
        /// Bars, such as mean BG by day of a site.
        case groups([AnalyticsGroupBar], convert: Bool)
    }

    struct OvernightHour: Identifiable, Equatable {
        var id: Int { hour }
        let hour: Int
        /// U/h in the current schedule.
        let scheduled: Double
        /// U/h Trio typically delivered: the median share of scheduled, applied to the current schedule.
        let delivered: Double
    }

    let id: String
    let topic: Topic
    let symbol: String
    let title: String
    /// One or two sentences: the idea in plain words.
    let summary: String
    /// How the idea came about, from the data.
    let why: [String]
    /// What to talk over with the care team.
    let discuss: [String]
    /// Limits of the evidence.
    let caveat: String?
    let visual: Visual
}

enum AnalyticsIdeas {
    static let overnightHighRatio = 1.4
    static let overnightLowRatio = 0.6
    static let minimumNights = 5
    /// A steady stretch counts as better with this much more time in range, or this much less time low.
    static let stretchTIRGap = 0.04
    static let stretchLowGap = 0.02
    static let trendDrop = 0.04

    static func ideas(for report: AnalyticsReport) -> [AnalyticsIdea] {
        var list: [AnalyticsIdea] = []
        list += overnight(report)
        list += steadyStretches(report)
        list += patterns(report)
        list += backAndForth(report)
        list += trend(report)
        return list
    }

    // MARK: Overnight basal

    static func overnight(_ report: AnalyticsReport) -> [AnalyticsIdea] {
        guard report.cleanNights >= minimumNights, let profile = report.latestProfile, !profile.basal.entries.isEmpty else { return [] }
        let bars = report.overnight.filter { $0.nights >= minimumNights }
        let hours = bars.map { bar in
            AnalyticsIdea.OvernightHour(
                hour: bar.hour,
                scheduled: profile.basal.value(atSecondsFromMidnight: bar.hour * 3600 + 1800),
                delivered: profile.basal.value(atSecondsFromMidnight: bar.hour * 3600 + 1800) * bar.ratio
            )
        }
        var ideas: [AnalyticsIdea] = []
        for more in [true, false] {
            let flagged = bars.filter { more ? $0.ratio >= overnightHighRatio : $0.ratio <= overnightLowRatio }.map(\.hour)
            guard let run = longestRun(flagged) else { continue }
            let inRun = bars.filter { run.contains($0.hour) }
            let ratio = AnalyticsEngine.medianDouble(inRun.map(\.ratio)) ?? 1
            let scheduled = hours.filter { run.contains($0.hour) }.map(\.scheduled)
            let delivered = hours.filter { run.contains($0.hour) }.map(\.delivered)
            let span = "\(AnalyticsEngine.hourText(run.lowerBound))–\(AnalyticsEngine.hourText(run.upperBound + 1))"
            let nights = inRun.map(\.nights).max() ?? report.cleanNights
            ideas.append(AnalyticsIdea(
                id: "overnight-\(more)",
                topic: .basal,
                symbol: "moon.stars.fill",
                title: "Look at scheduled basal \(span)",
                summary: "Trio \(more ? "added" : "held back") insulin in these hours on most clean nights. Its typical delivery was about \(rate(average(delivered))) U/h, against \(rate(average(scheduled))) U/h scheduled now.",
                why: [
                    "On \(nights) nights with no food after midnight, Trio delivered a median \(AnalyticsEngine.percent(ratio)) of scheduled basal \(span).",
                    more
                        ? "When the loop adds insulin night after night at the same hours, the schedule may sit below what's needed then, and Trio is making up the gap."
                        : "When the loop holds insulin back night after night at the same hours, the schedule may sit above what's needed then, and Trio is trimming it.",
                ],
                discuss: [
                    "Whether scheduled basal \(span) fits what Trio ends up delivering",
                    "Whether overnight ISF or target explain it instead",
                    "If anything changes, one small step at a time, then watching a few nights",
                ],
                caveat: "Delivery is compared with the schedule in effect each night. The picture applies that share to today's schedule, so it's approximate if basal changed during the period.",
                visual: .overnight(hours: hours, highlighted: run)
            ))
        }
        return ideas
    }

    /// The longest run of consecutive hours.
    static func longestRun(_ hours: [Int]) -> ClosedRange<Int>? {
        var best: ClosedRange<Int>?
        var start: Int?
        var previous: Int?
        for hour in hours.sorted() + [Int.max] {
            if let p = previous, hour == p + 1 {
                previous = hour
                continue
            }
            if let s = start, let p = previous, (best.map { p - s > $0.upperBound - $0.lowerBound } ?? true) { best = s ... p }
            start = hour
            previous = hour
        }
        return best
    }

    // MARK: Steady stretches

    static func steadyStretches(_ report: AnalyticsReport) -> [AnalyticsIdea] {
        guard let history = report.settings else { return [] }
        let candidates: [(idea: AnalyticsIdea, gap: Double)] = history.steady.compactMap { group in
            guard let best = group.stretches.first(where: \.best),
                  let recent = group.stretches.max(by: { $0.start < $1.start }),
                  best.start != recent.start, best.value != recent.value
            else { return nil }
            let tirGap = best.timeInRange - recent.timeInRange
            let lowGap = recent.low - best.low
            guard tirGap >= stretchTIRGap || (lowGap >= stretchLowGap && recent.low >= 0.04) else { return nil }
            let unit = group.kind.unit
            let setting = "\(group.block.lowercased()) \(group.kind.title.lowercased())"
            var why = [
                "\(group.kind.title) stayed at \(value(best.value)) \(unit) for \(best.days) days from \(day(best.start)): \(AnalyticsEngine.percent(best.timeInRange)) in range, \(lowText(best.low)) low.",
                "The most recent steady stretch, \(value(recent.value)) \(unit) for \(recent.days) days from \(day(recent.start)), had \(AnalyticsEngine.percent(recent.timeInRange)) in range, \(lowText(recent.low)) low.",
            ]
            if lowGap >= stretchLowGap { why.append("Most of the difference is time low, which is usually the first thing to look at.") }
            let idea = AnalyticsIdea(
                id: "steady-\(group.id)",
                topic: .settings,
                symbol: "star.fill",
                title: "\(group.block): \(value(best.value)) \(unit) went better",
                summary: "Of the values \(setting) held for 5+ days, \(value(best.value)) \(unit) had the best time in range. The most recent, \(value(recent.value)) \(unit), did less well.",
                why: why,
                discuss: [
                    "Whether \(setting) of \(value(best.value)) \(unit) is worth revisiting",
                    "What else was different in each stretch: school, activity, growth, illness, sites",
                ],
                caveat: "Settings are often changed because BG had been off, and life changes too. A better stretch is a lead to discuss, not proof that value is right.",
                visual: .stretches(group.stretches, recent: recent.start, unit: unit)
            )
            return (idea, max(tirGap, lowGap * 2))
        }
        return candidates.sorted { $0.gap > $1.gap }.prefix(3).map(\.idea)
    }

    // MARK: Patterns

    /// An idea for each pattern (not "worth watching"), using its own "things that could explain it".
    static func patterns(_ report: AnalyticsReport) -> [AnalyticsIdea] {
        report.patterns.compactMap { finding in
            guard finding.kind != .overnightBasal, !finding.considerations.isEmpty else { return nil }
            var why: [String] = []
            if finding.total > 0, finding.total != finding.count {
                why.append("It happened \(finding.count) of \(finding.total) times (\(finding.strength.lowercased())), so it's more than a one-off.")
            }
            why += finding.comparisons.prefix(2)
            if why.isEmpty { why.append("It showed up clearly enough in this period to be listed as a pattern.") }
            let visual: AnalyticsIdea.Visual
            if !finding.groups.isEmpty {
                visual = .groups(finding.groups, convert: finding.kind == .siteAge)
            } else {
                visual = .curves(finding)
            }
            return AnalyticsIdea(
                id: "pattern-\(finding.id)",
                topic: .pattern,
                symbol: finding.symbol,
                title: finding.title,
                summary: finding.observation,
                why: why,
                discuss: finding.considerations,
                caveat: nil,
                visual: visual
            )
        }
    }

    // MARK: Back and forth

    /// A time of day whose setting kept going back to an earlier value.
    static func backAndForth(_ report: AnalyticsReport) -> [AnalyticsIdea] {
        guard let history = report.settings else { return [] }
        let candidates = history.tracks.flatMap { track in track.slots.map { (track: track, slot: $0) } }
            .filter { $0.slot.returns >= 3 || $0.slot.quickReturns >= 2 }
            .sorted { ($0.slot.returns, $0.slot.quickReturns) > ($1.slot.returns, $1.slot.quickReturns) }
        guard let top = candidates.first else { return [] }
        let slot = top.slot
        let points = slot.points
        let returns = points.indices.filter { $0 >= 2 && points[$0].value == points[$0 - 2].value }.map { points[$0] }
        var why = [
            "\(top.track.kind.title) for \(slot.label) changed \(slot.changes) times and went back to an earlier value \(slot.returns)×" + (slot.quickReturns > 0 ? ", \(slot.quickReturns) of them within 3 days." : "."),
            "Going back soon after a change can mean it was judged before it had time to show, or that day-to-day variation (which the loop absorbs) was being chased.",
        ]
        if let before = history.beforeAfter {
            let difference = (before.editAfter - before.editBefore) - (before.baselineAfter - before.baselineBefore)
            if abs(difference) < 0.02 { why.append("The 48 hours after edits looked about like any other 48 hours.") }
        }
        let others = candidates.dropFirst().prefix(2).map { "\($0.track.kind.title.lowercased()) \($0.slot.label)" }
        if !others.isEmpty { why.append("The same happened with \(others.joined(separator: " and ")).") }
        return [AnalyticsIdea(
            id: "back-and-forth",
            topic: .habits,
            symbol: "arrow.triangle.2.circlepath",
            title: "Give changes longer to settle",
            summary: "\(top.track.kind.title) for \(slot.label) kept going back and forth. Agreeing how long to wait before judging a change could make each one easier to read.",
            why: why,
            discuss: [
                "A minimum time before judging a change, for example 3 or more days",
                "Changing one setting, for one time of day, at a time",
                "Writing down why each change was made, to look back on",
            ],
            caveat: nil,
            visual: .steps(points, returns: returns, unit: top.track.kind.unit)
        )]
    }

    // MARK: Trend

    static func trend(_ report: AnalyticsReport) -> [AnalyticsIdea] {
        guard let history = report.settings, history.weekly.count >= 3,
              let peakIndex = history.weekly.indices.max(by: { history.weekly[$0].timeInRange < history.weekly[$1].timeInRange }),
              let last = history.weekly.last, peakIndex < history.weekly.count - 1
        else { return [] }
        let peak = history.weekly[peakIndex]
        guard peak.timeInRange - last.timeInRange >= trendDrop else { return [] }
        let since = history.sittingStarts.filter { $0 >= peak.start }
        let step = history.trendDays == 1 ? "day" : "week"
        var why = [
            "Time in range went from \(AnalyticsEngine.percent(peak.timeInRange)) in the \(step) from \(day(peak.start)) to \(AnalyticsEngine.percent(last.timeInRange)) in the latest \(step).",
        ]
        if last.low > peak.low + 0.01 {
            why.append("Time low rose too, from \(lowText(peak.low)) to \(lowText(last.low)).")
        }
        why.append(since.isEmpty
            ? "Settings weren't edited in that time, so something else may have changed."
            : "Settings were edited in \(since.count) sitting\(since.count == 1 ? "" : "s") since then (dashed lines).")
        return [AnalyticsIdea(
            id: "trend",
            topic: .trend,
            symbol: "chart.line.downtrend.xyaxis",
            title: "Time in range slipped since \(day(peak.start))",
            summary: "Time in range fell \(Int(((peak.timeInRange - last.timeInRange) * 100).rounded())) points from its best \(step). Looking at what changed around then could explain it.",
            why: why,
            discuss: since.isEmpty
                ? ["What changed around \(day(peak.start)): routine, school, activity, growth, illness, sites or sensors"]
                : ["Whether the edits since \(day(peak.start)) are helping", "What else changed around then: routine, school, activity, growth, illness, sites or sensors"],
            caveat: "Short stretches move around on their own; a drop over a week or two is worth watching more than a single bad day.",
            visual: .trend(history.weekly, sittings: since)
        )]
    }

    // MARK: Formatting

    static func value(_ number: Double) -> String {
        var text = String(format: "%.2f", number)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    static func rate(_ number: Double) -> String { String(format: "%.2f", number) }

    private static func average(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }

    private static func lowText(_ share: Double) -> String { "\(String(format: "%.1f", share * 100))%" }

    private static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
}
