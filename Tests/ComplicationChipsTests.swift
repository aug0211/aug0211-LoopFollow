// LoopFollow
// ComplicationChipsTests.swift

import Foundation
@testable import LoopFollow
import Testing

/// The chips of the watch face's large complication: which slots show, what they read from a
/// loop status, and the basal as the iPhone shows it.
struct ComplicationChipsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    @Test("the first three slots show, an empty one is left out, and an unknown value is a dash")
    func slots() {
        var source = ComplicationChips.Source()
        source.iob = 0.62
        let chips = ComplicationChips.make(slots: ["iob", "none", "cob", "basal"], from: source)
        #expect(chips.map(\.slot) == ["iob", "cob"])
        #expect(chips.map(\.label) == ["IOB", "COB"])
        #expect(chips[0].value == "0.6U")
        #expect(chips[1].value == "\u{2013}")
    }

    @Test("a slot the complication cannot read for itself is left out")
    func onlyDirectSlots() {
        var source = ComplicationChips.Source()
        source.iob = 1
        source.sensorChange = now.addingTimeInterval(-86400)
        source.carbsToday = 80
        source.profileName = "Day"
        let chips = ComplicationChips.make(slots: ["sage", "iob", "carbsToday"], from: source)
        #expect(chips.map(\.slot) == ["iob"])
        #expect(ComplicationChips.make(slots: ["sage", "profile", "override"], from: source).isEmpty)
    }

    @Test("the basal is the scheduled rate, with the temp basal after it while one differs")
    func basal() {
        #expect(ComplicationChips.basalText(scheduled: 0.85, temp: nil) == "0.85")
        #expect(ComplicationChips.basalText(scheduled: 0.85, temp: 0.85) == "0.85")
        #expect(ComplicationChips.basalText(scheduled: 0.85, temp: 0.15) == ".85\u{2192}.15")
        #expect(ComplicationChips.basalText(scheduled: 1.2, temp: 0) == "1.20\u{2192}.00")
        #expect(ComplicationChips.basalText(scheduled: nil, temp: 0.15) == "0.15")
        #expect(ComplicationChips.basalText(scheduled: nil, temp: nil) == nil)
    }

    @Test("the scheduled rate is the step the time of day falls in, in the profile's time zone")
    func schedule() {
        let steps = [WidgetBasalStep(seconds: 0, rate: 0.9), WidgetBasalStep(seconds: 6 * 3600, rate: 0.85), WidgetBasalStep(seconds: 22 * 3600, rate: 0.7)]
        let midnight = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 86400))
        #expect(ComplicationChips.scheduledBasal(steps, utcOffset: 0, at: midnight.addingTimeInterval(3 * 3600)) == 0.9)
        #expect(ComplicationChips.scheduledBasal(steps, utcOffset: 0, at: midnight.addingTimeInterval(7 * 3600)) == 0.85)
        // Five hours behind UTC, 02:00 UTC is 21:00 the evening before.
        #expect(ComplicationChips.scheduledBasal(steps, utcOffset: -5 * 3600, at: midnight.addingTimeInterval(2 * 3600)) == 0.85)
        #expect(ComplicationChips.scheduledBasal(steps, utcOffset: -5 * 3600, at: midnight.addingTimeInterval(4 * 3600)) == 0.7)
        #expect(ComplicationChips.scheduledBasal([], utcOffset: 0, at: midnight) == nil)
    }

    @Test("a Trio status gives IOB, COB and the temp basal it set while that still runs")
    func trioStatus() {
        let status: [String: Any] = [
            "openaps": [
                "iob": ["iob": 0.61],
                "suggested": ["COB": 10.0, "eventualBG": 128.0, "timestamp": iso(now.addingTimeInterval(-60)), "reason": "COB: 10, CR: 12, TDD: 21.5"],
                "enacted": ["rate": 0.15, "duration": 30.0, "timestamp": iso(now.addingTimeInterval(-600))],
            ],
            "pump": ["reservoir": 42.0],
        ]
        let source = ComplicationChips.source(deviceStatus: status, units: "mg/dL", delta: -3, scheduledBasal: 0.85, now: now)
        let chips = ComplicationChips.make(slots: ["iob", "cob", "basal"], from: source ?? .init())
        #expect(chips.map(\.value) == ["0.6U", "10g", ".85\u{2192}.15"])
        #expect(source?.carbRatio == 12)
        #expect(source?.tdd == 21.5)
        #expect(source?.statusAt == now.addingTimeInterval(-60))
    }

    @Test("a temp basal that has run out leaves the scheduled rate")
    func endedTemp() {
        let status: [String: Any] = [
            "openaps": [
                "iob": ["iob": 0.2],
                "enacted": ["rate": 0.15, "duration": 30.0, "timestamp": iso(now.addingTimeInterval(-3600))],
            ],
        ]
        let source = ComplicationChips.source(deviceStatus: status, units: "mg/dL", delta: nil, scheduledBasal: 0.85, now: now)
        #expect(source?.basalText == "0.85")
    }

    @Test("a refresh brings up to date what the status knows and keeps the rest")
    func refresh() {
        let chips = [
            WidgetChip(slot: "iob", label: "IOB", value: "0.9U"),
            WidgetChip(slot: "sage", label: "SAGE", value: "5d 7h"),
        ]
        var source = ComplicationChips.Source()
        source.iob = 0.6
        let fresh = ComplicationChips.refreshed(chips, from: source)
        #expect(fresh.map(\.value) == ["0.6U", "5d 7h"])
    }

    @Test("a record that is no loop status is not read")
    func notAStatus() {
        #expect(ComplicationChips.source(deviceStatus: ["uploader": ["battery": 80.0]], units: "mg/dL", delta: nil, scheduledBasal: nil) == nil)
    }
}
