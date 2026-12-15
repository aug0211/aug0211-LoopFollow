// LoopFollow
// AnalyticsBasalCheckTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct AnalyticsBasalCheckTests {
    private let utc = TimeZone(identifier: "UTC")!
    /// A Monday at midnight UTC.
    private let base = Date(timeIntervalSince1970: 1_798_934_400)

    private func at(_ hours: Double) -> Date { base.addingTimeInterval(hours * 3600) }

    private func context(days: Double, carbs: [AnalyticsCarb] = [], doses: [AnalyticsDose] = [], temps: [AnalyticsTempBasal] = []) -> AnalyticsEngine.Context {
        let readings = stride(from: 0.0, to: days * 24 * 60, by: 5).map { AnalyticsReading(date: base.addingTimeInterval($0 * 60), sgv: 110) }
        let data = AnalyticsDataset(
            start: base, end: at(days * 24), readings: readings, carbs: carbs, doses: doses, tempBasals: temps,
            overrides: [], siteChanges: [],
            profiles: [AnalyticsProfile(
                start: base.addingTimeInterval(-86400),
                basal: AnalyticsSchedule(entries: [.init(seconds: 0, value: 0.6)]),
                carbRatio: AnalyticsSchedule(entries: [.init(seconds: 0, value: 13.5)])
            )],
            timeZone: utc
        )
        return AnalyticsEngine.Context(data: data, lowLine: 70, highLine: 180)
    }

    @Test("Hours with food or a manual bolus in them, or too soon after, are left out")
    func skipsFoodHours() {
        let c = context(
            days: 1,
            carbs: [AnalyticsCarb(date: at(9.2), carbs: 38, fat: 0, protein: 0, isFPUChild: false)],
            doses: [AnalyticsDose(date: at(18.5), units: 1, isAutomatic: false)]
        )
        let samples = AnalyticsBasalCheck.samples(c)
        let byHour = Dictionary(uniqueKeysWithValues: samples.map { ($0.hour, $0) })
        #expect(byHour[9] == nil) // carbs inside the hour
        #expect(byHour[11] == nil) // under 3 hours after
        #expect(byHour[12] == nil) // 2.8 hours after, under the shortest gap
        #expect(abs((byHour[13]?.hoursSinceFood ?? 0) - 3.8) < 0.0001)
        #expect(byHour[18] == nil) // manual bolus inside the hour
        #expect(byHour[3]?.hoursSinceFood == AnalyticsBasalSample.cap)
        #expect(AnalyticsBasalCheck.hours(samples, gap: 4, days: .all).contains { $0.hour == 13 } == false)
        #expect(AnalyticsBasalCheck.hours(samples, gap: 3, days: .all).contains { $0.hour == 13 })
    }

    @Test("Ratio counts temp basals and SMBs against scheduled")
    func ratio() {
        let c = context(
            days: 1,
            doses: [AnalyticsDose(date: at(13.5), units: 0.3, isAutomatic: true)],
            temps: [AnalyticsTempBasal(start: at(13), minutes: 60, rate: 0.9)]
        )
        let sample = AnalyticsBasalCheck.samples(c).first { $0.hour == 13 }
        #expect(abs((sample?.delivered ?? 0) - 1.2) < 0.0001)
        #expect(abs((sample?.ratio ?? 0) - 2) < 0.0001)
    }

    @Test("Blocks cover the whole day and need enough days for each hour")
    func blocks() {
        func hour(_ h: Int, _ ratio: Double, days: Int = 5) -> AnalyticsBasalHour {
            AnalyticsBasalHour(hour: h, days: days, ratio: ratio, pooledRatio: ratio, medianBG: 120, medianDrift: 0, medianDelivered: 0.6 * ratio)
        }
        let blocks = AnalyticsBasalCheck.blocks([
            hour(10, 1.3), hour(11, 1.5), hour(12, 1.4), hour(13, 1.0), hour(14, 0.6), hour(15, 1.6, days: 2), hour(17, 1.3),
        ])
        typealias Block = AnalyticsBasalCheck.Block
        #expect(blocks == [
            Block(first: 0, last: 9, verdict: .noData, ratio: nil, medianBG: nil),
            Block(first: 10, last: 12, verdict: .more, ratio: 1.4, medianBG: 120),
            Block(first: 13, last: 13, verdict: .aboutRight, ratio: 1.0, medianBG: 120),
            Block(first: 14, last: 14, verdict: .less, ratio: 0.6, medianBG: 120),
            Block(first: 15, last: 16, verdict: .noData, ratio: nil, medianBG: nil),
            Block(first: 17, last: 17, verdict: .more, ratio: 1.3, medianBG: 120),
            Block(first: 18, last: 23, verdict: .noData, ratio: nil, medianBG: nil),
        ])
    }

    @Test("Day filter splits weekends from weekdays")
    func dayFilter() {
        let samples = AnalyticsBasalCheck.samples(context(days: 7))
        let weekend = AnalyticsBasalCheck.hours(samples, gap: 4, days: .weekends)
        let weekday = AnalyticsBasalCheck.hours(samples, gap: 4, days: .weekdays)
        #expect(weekend.first?.days == 2)
        #expect(weekday.first?.days == 5)
    }
}
