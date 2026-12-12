// LoopFollow
// ProfileTargetSegmentsTests.swift

import Foundation
import HealthKit
@testable import LoopFollow
import Testing

@Suite(.serialized)
struct ProfileTargetSegmentsTests {
    private func mgdl(_ value: Double) -> HKQuantity {
        HKQuantity(unit: .milligramsPerDeciliter, doubleValue: value)
    }

    private func withTargets(low: [(Int, Double)], high: [(Int, Double)], _ body: (ProfileManager) -> Void) {
        let manager = ProfileManager.shared
        let savedLow = manager.targetLowSchedule
        let savedHigh = manager.targetHighSchedule
        let savedTimeZone = manager.timezone
        defer {
            manager.targetLowSchedule = savedLow
            manager.targetHighSchedule = savedHigh
            manager.timezone = savedTimeZone
        }
        manager.targetLowSchedule = low.map { .init(timeAsSeconds: $0.0, value: mgdl($0.1)) }
        manager.targetHighSchedule = high.map { .init(timeAsSeconds: $0.0, value: mgdl($0.1)) }
        manager.timezone = TimeZone(secondsFromGMT: 0)!
        body(manager)
    }

    private func utc(_ string: String) -> Date {
        ISO8601DateFormatter().date(from: string)!
    }

    @Test("steps where a single target changes")
    func stepsAtChange() {
        withTargets(low: [(0, 110), (6 * 3600, 100)], high: [(0, 110), (6 * 3600, 100)]) { manager in
            let segments = manager.targetSegments(from: utc("2026-12-12T05:00:00Z"), to: utc("2026-12-12T07:00:00Z"))
            #expect(segments.map(\.low) == [110, 100])
            #expect(segments.map(\.high) == [110, 100])
            #expect(segments.map(\.start) == [utc("2026-12-12T05:00:00Z"), utc("2026-12-12T06:00:00Z")])
        }
    }

    @Test("keeps a range and repeats across midnight")
    func rangeAcrossMidnight() {
        withTargets(low: [(0, 100), (22 * 3600, 110)], high: [(0, 120)]) { manager in
            let segments = manager.targetSegments(from: utc("2026-12-12T21:00:00Z"), to: utc("2026-12-13T01:00:00Z"))
            #expect(segments.map(\.low) == [100, 110, 100])
            #expect(segments.map(\.high) == [120, 120, 120])
            #expect(segments.map(\.start) == [utc("2026-12-12T21:00:00Z"), utc("2026-12-12T22:00:00Z"), utc("2026-12-13T00:00:00Z")])
        }
    }

    @Test("is empty without a target schedule")
    func emptyWithoutSchedule() {
        withTargets(low: [], high: []) { manager in
            #expect(manager.targetSegments(from: utc("2026-12-12T00:00:00Z"), to: utc("2026-12-12T06:00:00Z")).isEmpty)
        }
    }

    @Test("step points hold each value until the next change")
    func stepPoints() {
        let start = utc("2026-12-12T05:00:00Z")
        let change = utc("2026-12-12T06:00:00Z")
        let end = utc("2026-12-12T07:00:00Z")
        let points = BGChartModel.targetStepPoints([(start, 110, 110), (change, 100, 100)], end: end)
        #expect(points.map(\.date) == [start, change, change, end])
        #expect(points.map(\.low) == [110, 110, 100, 100])
        #expect(Set(points.map(\.id)).count == points.count)
    }
}
