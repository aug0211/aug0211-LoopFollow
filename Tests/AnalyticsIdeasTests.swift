// LoopFollow
// AnalyticsIdeasTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct AnalyticsIdeasTests {
    private let base = Date(timeIntervalSince1970: 1_798_934_400)
    private func day(_ days: Double) -> Date { base.addingTimeInterval(days * 86400) }

    private func history(
        steady: [AnalyticsSettingsHistory.SteadyGroup] = [],
        weekly: [AnalyticsSettingsHistory.Week] = [],
        tracks: [AnalyticsSettingsHistory.Track] = [],
        sittings: [Date] = []
    ) -> AnalyticsSettingsHistory {
        AnalyticsSettingsHistory(
            saves: sittings.count, sittings: sittings.count, reversalShare: 0, sittingsByHour: Array(repeating: 0, count: 24),
            beforeAfter: nil, tracks: tracks, steady: steady, weekly: weekly, trendDays: 7, sittingStarts: sittings
        )
    }

    private func report(overnight: [AnalyticsHourBar] = [], cleanNights: Int = 0, basal: Double = 0.65,
                        settings: AnalyticsSettingsHistory? = nil) -> AnalyticsReport
    {
        var report = AnalyticsReport(
            start: base, end: day(28), readingCount: 8000, coverage: 0.99, timeInRange: 0.93, findings: [], overrides: [],
            overnight: overnight, cleanNights: cleanNights, siteDays: [], lowLine: 70, highLine: 180
        )
        report.settings = settings
        report.latestProfile = AnalyticsProfile(
            start: base,
            basal: AnalyticsSchedule(entries: [.init(seconds: 0, value: basal)]),
            carbRatio: AnalyticsSchedule(entries: [.init(seconds: 0, value: 10)])
        )
        return report
    }

    @Test("Longest run of consecutive hours")
    func longestRun() {
        #expect(AnalyticsIdeas.longestRun([3]) == 3 ... 3)
        #expect(AnalyticsIdeas.longestRun([0, 2, 3, 4, 6]) == 2 ... 4)
        #expect(AnalyticsIdeas.longestRun([]) == nil)
    }

    @Test("Overnight idea for hours Trio ran well above schedule, with delivery in U/h")
    func overnightIdea() {
        let bars = (0 ..< 7).map { AnalyticsHourBar(hour: $0, ratio: $0 == 3 ? 2.3 : 1.0, nights: 11) }
        let ideas = AnalyticsIdeas.overnight(report(overnight: bars, cleanNights: 11))
        #expect(ideas.count == 1)
        #expect(ideas.first?.title == "Look at scheduled basal 3 AM–4 AM")
        guard case let .overnight(hours, highlighted) = ideas.first?.visual else {
            Issue.record("Expected an overnight picture")
            return
        }
        #expect(highlighted == 3 ... 3)
        #expect(abs((hours.first { $0.hour == 3 }?.delivered ?? 0) - 1.495) < 0.001)
        // Too few clean nights: no idea.
        #expect(AnalyticsIdeas.overnight(report(overnight: bars, cleanNights: 3)).isEmpty)
    }

    @Test("A steady stretch idea needs the best value to clearly beat the most recent one")
    func stretchIdea() {
        func stretch(_ start: Double, _ value: Double, tir: Double, low: Double, best: Bool = false) -> AnalyticsSettingsHistory.Stretch {
            .init(start: day(start), days: 6, value: value, timeInRange: tir, low: low, high: 1 - tir - low, best: best)
        }
        let clear = AnalyticsSettingsHistory.SteadyGroup(block: "Morning 7–11 AM", kind: .basal, stretches: [
            stretch(1, 0.55, tir: 0.99, low: 0.014, best: true), stretch(13, 0.65, tir: 0.90, low: 0.064),
        ])
        let close = AnalyticsSettingsHistory.SteadyGroup(block: "Midday 11 AM–3 PM", kind: .basal, stretches: [
            stretch(1, 0.55, tir: 0.95, low: 0.01, best: true), stretch(13, 0.6, tir: 0.94, low: 0.01),
        ])
        let recentIsBest = AnalyticsSettingsHistory.SteadyGroup(block: "Evening 6 PM–12 AM", kind: .basal, stretches: [
            stretch(1, 1.2, tir: 0.80, low: 0.01), stretch(13, 1.3, tir: 0.95, low: 0.01, best: true),
        ])
        let ideas = AnalyticsIdeas.steadyStretches(report(settings: history(steady: [close, clear, recentIsBest])))
        #expect(ideas.map(\.id) == ["steady-\(clear.id)"])
    }

    @Test("A trend idea when time in range drops 4+ points from its best, naming edits since")
    func trendIdea() {
        let weeks = [0.95, 0.95, 0.92, 0.89].enumerated().map { index, tir in
            AnalyticsSettingsHistory.Week(start: day(Double(index) * 7), timeInRange: tir, low: 0.02)
        }
        let ideas = AnalyticsIdeas.trend(report(settings: history(weekly: weeks, sittings: [day(-2), day(10), day(20)])))
        #expect(ideas.count == 1)
        guard case let .trend(_, sittings) = ideas.first?.visual else {
            Issue.record("Expected a trend picture")
            return
        }
        #expect(sittings == [day(10), day(20)])

        let flat = [0.95, 0.94, 0.93].enumerated().map { AnalyticsSettingsHistory.Week(start: day(Double($0.offset) * 7), timeInRange: $0.element, low: 0.02) }
        #expect(AnalyticsIdeas.trend(report(settings: history(weekly: flat))).isEmpty)
    }

    @Test("A setting that keeps returning to an earlier value suggests giving changes longer")
    func backAndForth() {
        let values = [1.05, 1.1, 1.05, 1.1, 1.05, 1.25]
        let points = values.enumerated().map { AnalyticsSettingsHistory.Point(date: day(Double($0.offset) * 2), value: $0.element) }
        let slot = AnalyticsSettingsHistory.Slot(label: "12 AM–2 AM", points: points, changes: 5, returns: 3, quickReturns: 3)
        let ideas = AnalyticsIdeas.backAndForth(report(settings: history(tracks: [.init(kind: .basal, slots: [slot])])))
        #expect(ideas.first?.id == "back-and-forth")
        guard case let .steps(_, returns, _) = ideas.first?.visual else {
            Issue.record("Expected a steps picture")
            return
        }
        #expect(returns.count == 3)
    }

    @Test("Custom periods cover whole days, end no later than now, and are capped")
    func periodRange() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = base.addingTimeInterval(15 * 3600)
        let custom = AnalyticsPeriod.custom(start: base.addingTimeInterval(-3 * 86400 + 7200), end: now)
        let range = custom.range(now: now, calendar: calendar)
        #expect(range.start == calendar.startOfDay(for: base.addingTimeInterval(-3 * 86400 + 7200)))
        #expect(range.end == now)

        let long = AnalyticsPeriod.custom(start: base.addingTimeInterval(-400 * 86400), end: now).range(now: now, calendar: calendar)
        #expect(long.end.timeIntervalSince(long.start) <= Double(AnalyticsPeriod.maximumDays) * 86400)

        for count in AnalyticsPeriod.weekChoices {
            let range = AnalyticsPeriod.weeks(count).range(now: now, calendar: calendar)
            #expect(range.end.timeIntervalSince(range.start) == Double(count) * 7 * 86400)
        }
    }
}
