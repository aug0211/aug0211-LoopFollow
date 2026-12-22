// LoopFollow
// AnalyticsCalibrationTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct AnalyticsCalibrationTests {
    private let utc = TimeZone(identifier: "UTC")!
    /// Midnight UTC.
    private let base = Date(timeIntervalSince1970: 1_798_934_400)

    private func at(_ hours: Double) -> Date { base.addingTimeInterval(hours * 3600) }

    /// A day of steady glucose with a loop every 5 minutes, and the 6 hours before it.
    private var readings: [AnalyticsReading] {
        stride(from: -6.0 * 60, to: 24 * 60, by: 5).map { AnalyticsReading(date: base.addingTimeInterval($0 * 60), sgv: 110, direction: "Flat") }
    }

    private var loops: [CGMCalibrationInputs.Loop] {
        readings.map { .init(at: $0.date, activity: 0.003, isf: 100, forecastName: "UAM", forecast: Array(repeating: 110, count: 7)) }
    }

    private func analyze(
        readings: [AnalyticsReading]? = nil, loops: [CGMCalibrationInputs.Loop]? = nil,
        events: AnalyticsCalibrationEvents = AnalyticsCalibrationEvents(), calibrations: [Date] = []
    ) -> AnalyticsCalibrationReport {
        AnalyticsCalibration.report(
            readings: readings ?? self.readings, loops: loops ?? self.loops, events: events, calibrations: calibrations,
            start: base, end: at(24), steadyMinutes: 20, profileISF: 100, timeZone: utc
        )
    }

    @Test func aMealSplitsASteadyDayInTwo() {
        var events = AnalyticsCalibrationEvents()
        events.carbs = [.init(at: at(12), grams: 20)]
        let report = analyze(events: events, calibrations: [at(3), at(12.5), at(-1)])

        #expect(report.checks == 288)
        #expect(report.windows.map(\.start) == [at(0), at(13.5)])
        #expect(report.windows.map(\.end) == [at(12), at(24)])
        #expect(report.windowsPerDay == 2)
        #expect(report.typicalMinutes == 675)
        #expect(report.minutesByHour[3] == 60)
        #expect(report.minutesByHour[12] == 0)
        #expect(report.minutesByHour[13] == 30)
        #expect(report.blockers == [.init(name: "carbs eaten recently", share: 18.0 / 288)])
        #expect(report.calibrations == 2)
        #expect(report.calibrationsAtGoodTimes == 1)
    }

    @Test func anOverrideBlocksForItsFirstTwoHoursOnly() {
        var events = AnalyticsCalibrationEvents()
        events.presets = [.init(preset: .init(kind: "Override", name: "Low Need", start: at(6)), end: at(11))]
        let report = analyze(events: events)
        #expect(report.windows.map(\.start) == [at(0), at(8)])
        #expect(report.blockers.map(\.name) == ["override in its first 2 hours"])
    }

    @Test func oneJumpyReadingBlocksUntilItIsOutOfTheStretch() {
        var jumpy = readings
        let index = jumpy.firstIndex { $0.date == at(6) }!
        jumpy[index] = AnalyticsReading(date: at(6), sgv: 125, direction: "Flat")
        let report = analyze(readings: jumpy)
        #expect(report.windows.count == 2)
        #expect(report.windows.first?.end == at(6))
        #expect(report.blockers.contains { $0.name == "readings unstable" })
    }

    /// The sensor's own reading decides, as in the alarm: a calibration corrects that one.
    @Test func rawReadingsAreCheckedUnderSmoothedOnes() {
        let smoothed = readings.enumerated().map { offset, reading in
            AnalyticsReading(date: reading.date, sgv: 110, raw: offset % 2 == 0 ? 100 : 120, direction: "Flat")
        }
        let report = analyze(readings: smoothed)
        #expect(report.windows.isEmpty)
        #expect(report.typicalMinutes == nil)
        #expect(report.bestHours() == nil)
    }

    /// Nightscout's times are a few tenths of a second off their 5 minutes, which is no missing reading.
    @Test func readingTimesALittleOffAreNoGap() {
        let entries: [[String: Any]] = readings.enumerated().map { index, reading -> [String: Any] in
            let offset = Double(index % 2) * 0.1 + Double(index) * 0.0001
            let millis = (reading.date.timeIntervalSince1970 + offset) * 1000
            return ["date": millis, "sgv": 110, "direction": "Flat"]
        }
        let report = analyze(readings: entries.compactMap { AnalyticsLoader.reading(from: $0) })
        #expect(report.checks == 288)
        #expect(report.blockers.isEmpty)
        #expect(report.windows.count == 1)
    }

    @Test func withoutTriosRecordsNothingIsAGoodTime() {
        let report = analyze(loops: [])
        #expect(!report.hasLoops)
        #expect(report.windows.isEmpty)
        #expect(report.blockers == [.init(name: "no recent loop", share: 1)])
    }

    @Test func eventsAreReadFromTreatments() {
        func stamp(_ hours: Double) -> String { AnalyticsLoader.isoFormatter.string(from: at(hours)) }
        let events = AnalyticsCalibrationEvents(treatments: [
            ["eventType": "Carb Correction", "carbs": 12, "created_at": stamp(8)],
            // Trio's fat and protein, later: not carbs that raise glucose fast.
            ["eventType": "Carb Correction", "carbs": 5, "fpuID": "A", "id": "A", "created_at": stamp(9)],
            ["eventType": "Exercise", "enteredBy": "Trio", "notes": "Soccer", "duration": 120, "created_at": stamp(3)],
            ["eventType": "Exercise", "enteredBy": "Trio", "notes": "Post Low", "duration": 60, "created_at": stamp(4)],
            ["eventType": "Sensor Start", "created_at": stamp(1)],
        ])
        #expect(events.carbs == [.init(at: at(8), grams: 12)])
        #expect(events.exercise.isEmpty)
        #expect(events.sensorStarts == [at(1)])
        #expect(events.presets.map(\.preset.name) == ["Soccer", "Post Low"])
        // The next override ends the one before it.
        #expect(events.presets.map(\.end) == [at(4), at(5)])
    }

    @Test func bestHoursGoAroundMidnight() {
        #expect(AnalyticsCalibrationReport.hoursText(from: 1) == "1–5 AM")
        #expect(AnalyticsCalibrationReport.hoursText(from: 22) == "10 PM–2 AM")
        #expect(AnalyticsCalibrationReport.hoursText(from: 10) == "10 AM–2 PM")
        #expect(AnalyticsCalibrationReport.hoursText(from: 20) == "8 PM–12 AM")
    }
}
