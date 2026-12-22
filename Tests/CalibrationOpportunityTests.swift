// LoopFollow
// CalibrationOpportunityTests.swift

import Foundation
@testable import LoopFollow
import Testing

/// The same cases as LF Hub's CalibrationOpportunityTests, so the app and the hub agree.
struct CalibrationOpportunityTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Readings every 5 minutes for 90 minutes, the newest `endingAgo` before now; `mgdl` takes how many minutes ago.
    private func readings(endingAgo: TimeInterval = 60, _ mgdl: (Double) -> Double) -> [CGMCalibrationCheck.Reading] {
        stride(from: 90.0, through: 0, by: -5).map { ago in
            CGMCalibrationCheck.Reading(at: now.addingTimeInterval(-endingAgo - ago * 60), mgdl: mgdl(ago + endingAgo / 60), direction: "Flat")
        }
    }

    private func loop(activity: Double = 0.003, isf: Double = 100, forecast: [Double] = Array(repeating: 110, count: 8),
                      ago: TimeInterval = 120) -> CGMCalibrationInputs.Loop
    {
        CGMCalibrationInputs.Loop(at: now.addingTimeInterval(-ago), activity: activity, isf: isf, forecastName: "UAM", forecast: forecast)
    }

    private func steady() -> CGMCalibrationCheck {
        CGMCalibrationCheck(readings: readings { _ in 110 }, loop: loop(), carbs: [], presets: [],
                            sensorStart: now.addingTimeInterval(-3 * 86400), profileISF: 100, mmol: false)
    }

    private func blockers(_ check: CGMCalibrationCheck, lastCalibration: Date? = nil) -> [String] {
        check.opportunity(now: now, steadyMinutes: 20, quiet: 12 * 3600, lastCalibration: lastCalibration).blockers
    }

    @Test func steadyGlucoseIsAnOpportunity() {
        let result = steady().opportunity(now: now, steadyMinutes: 20, quiet: 12 * 3600, lastCalibration: nil)
        #expect(result.isOpportunity)
        #expect(result.glucose == 110)
    }

    @Test func movingGlucoseIsNot() {
        var check = steady()
        check.readings = readings { 150 - $0 * 1.4 }
        #expect(blockers(check).contains("glucose changing"))

        check = steady()
        let last = check.readings[check.readings.count - 1]
        check.readings[check.readings.count - 1] = .init(at: last.at, mgdl: last.mgdl, direction: "FortyFiveUp")
        #expect(blockers(check).contains("trend arrow not flat"))

        // Steady for 10 minutes after a rise is not yet 20 minutes steady.
        check = steady()
        check.readings = readings { $0 <= 11 ? 150 : 150 - ($0 - 11) * 1.5 }
        #expect(blockers(check).contains("glucose changing"))

        check = steady()
        let jump = check.readings[check.readings.count - 3]
        check.readings[check.readings.count - 3] = .init(at: jump.at, mgdl: 122, direction: "Flat")
        #expect(blockers(check).contains("readings unstable"))

        check = steady()
        check.readings.removeSubrange((check.readings.count - 6) ..< (check.readings.count - 3))
        #expect(blockers(check).contains("readings missing"))

        check = steady()
        check.readings = readings(endingAgo: 16 * 60) { _ in 110 }
        #expect(blockers(check) == ["no recent CGM reading"])

        check = steady()
        check.readings = readings { _ in 62 }
        #expect(blockers(check).contains("CGM outside 70-250 mg/dL"))
    }

    @Test func insulinCarbsForecastAndExerciseBlock() {
        var check = steady()
        check.loop = loop(activity: 0.012)
        #expect(blockers(check).contains("insulin acting strongly"))
        check.loop = loop(activity: 0.005)
        #expect(blockers(check).isEmpty)
        // An ISF uploaded in mmol/L counts as the profile's mg/dL.
        check.loop = loop(activity: 0.012, isf: 5.5)
        #expect(blockers(check).contains("insulin acting strongly"))
        check.loop = loop(ago: 16 * 60)
        #expect(blockers(check).contains("no recent loop"))
        check.loop = loop(forecast: [110, 108, 106, 103, 100, 97, 94, 92])
        #expect(blockers(check).contains("Trio expects glucose to move"))

        check = steady()
        check.carbs = [.init(at: now.addingTimeInterval(-12 * 60), grams: 6)]
        #expect(blockers(check).contains("carbs eaten recently"))
        check.carbs = [.init(at: now.addingTimeInterval(-60 * 60), grams: 30)]
        #expect(blockers(check).contains("carbs eaten recently"))
        check.carbs = [.init(at: now.addingTimeInterval(-60 * 60), grams: 10), .init(at: now.addingTimeInterval(-100 * 60), grams: 60)]
        #expect(blockers(check).isEmpty)

        check = steady()
        check.presets = [.init(kind: "Override", name: "Soccer practice", start: now.addingTimeInterval(-600))]
        #expect(blockers(check).contains("exercise"))
        check.presets = []
        check.exerciseTreatment = true
        #expect(blockers(check).contains("exercise"))

        check = steady()
        check.sensorStart = now.addingTimeInterval(-9 * 3600)
        #expect(blockers(check).contains("new sensor"))

        #expect(blockers(steady(), lastCalibration: now.addingTimeInterval(-2 * 3600)).contains("calibrated recently"))
        #expect(blockers(steady(), lastCalibration: now.addingTimeInterval(-13 * 3600)).isEmpty)
    }

    @Test func onlyCalibrationsThatMayHaveAppliedCount() {
        func record(_ status: CGMCalibrationStatus, hoursAgo: Double) -> CGMCalibrationRecord {
            let at = now.addingTimeInterval(-hoursAgo * 3600)
            return CGMCalibrationRecord(commandID: UUID().uuidString, glucose: 110, measuredAt: at, sentAt: at, sentBy: "Dad", mmol: false,
                                        flags: [], events: [CGMCalibrationEvent(status: status, at: at, reason: nil, local: status == .notSent)])
        }
        let records = [record(.accepted, hoursAgo: 5), record(.rejected, hoursAgo: 2), record(.notSent, hoursAgo: 1)]
        #expect(CGMCalibrationOpportunity.lastCalibration(now: now, records: records) == now.addingTimeInterval(-5 * 3600))
        #expect(CGMCalibrationOpportunity.lastCalibration(now: now, records: [record(.refused, hoursAgo: 1)]) == nil)
    }

    @Test func alertTextAndDefaults() {
        #expect(CGMCalibrationOpportunity.body(glucose: 110, steadyMinutes: 20, mmol: false)
            == "Glucose has been steady at 110 mg/dL for 20 minutes and should stay steady. Take a finger stick and calibrate now.")
        let alarm = Alarm(type: .calibrationOpportunity)
        #expect(alarm.activeOption == .day)
        #expect(alarm.playSoundOption == .never)
        #expect(alarm.snoozeDuration == 0)
        #expect(CGMCalibrationOpportunity.steadyMinutes(alarm) == 20)
        #expect(CGMCalibrationOpportunity.quiet(alarm) == 12 * 3600)
        #expect(AlarmType.calibrationOpportunity.canAcknowledge)
    }

    @Test func atMostEveryIsTheWait() {
        var alarm = Alarm(type: .calibrationOpportunity)
        alarm.threshold = 0.25
        #expect(CGMCalibrationOpportunity.quiet(alarm) == 15 * 60)
    }

    /// Trio uploads every override as an Exercise treatment; the checks go by its name instead.
    @Test func trioOverridesAreNotExerciseTreatments() {
        func entry(_ enteredBy: String, _ notes: String) -> [String: AnyObject] {
            ["eventType": "Exercise" as AnyObject, "enteredBy": enteredBy as AnyObject, "notes": notes as AnyObject,
             "duration": 60 as AnyObject, "created_at": "2027-01-15T07:40:00.000Z" as AnyObject]
        }
        #expect(CGMCalibrationInputs.exercise(from: [entry("Trio", "🍭 Post Low"), entry("Trio", "⚽️ Soccer")]).isEmpty)
        let own = CGMCalibrationInputs.exercise(from: [entry("Nightscout", "Swim meet")])
        #expect(own.count == 1)
        #expect(own.first.map { $0.end.timeIntervalSince($0.start) } == 3600)
        #expect(CGMCalibrationCheck.isExercise("⚽️ Soccer"))
        #expect(!CGMCalibrationCheck.isExercise("🍭 Post Low"))
    }

    /// Less insulin after sugar ("Post Low") moves glucose all its short time; a need on for hours has settled.
    @Test(arguments: [
        ("Override", "🍭 Post Low", 15.0, true), ("Override", "🍭 Post Low", 50.0, true),
        ("Override", "Stuck High", 116.0, true), ("Override", "Stuck High", 121.0, false), ("Override", "Low Need", 220.0, false),
        ("Temp target", "Sick day", 10.0, true), ("Temp target", "Sick day", 125.0, false),
    ])
    func overridesAndTempTargetsBlockForTheirFirstTwoHours(kind: String, name: String, minutes: Double, blocks: Bool) {
        var check = steady()
        check.presets = [.init(kind: kind, name: name, start: now.addingTimeInterval(-minutes * 60))]
        #expect(blockers(check) == (blocks ? ["\(kind.lowercased()) in its first 2 hours"] : []))
        let result = check.opportunity(now: now, steadyMinutes: 20, quiet: 0, lastCalibration: nil)
        let reason = kind == "Override" ? "Override" : "Target"
        let expected = blocks ? reason : "Good"
        #expect(CGMCalibrationOpportunity.rowText(result) == expected)
    }

    @Test func infoRowSaysGoodOrTheOneThingInTheWay() {
        func row(_ check: CGMCalibrationCheck) -> String {
            CGMCalibrationOpportunity.rowText(check.opportunity(now: now, steadyMinutes: 20, quiet: 0, lastCalibration: nil))
        }
        #expect(row(steady()) == "Good")

        var check = steady()
        check.carbs = [.init(at: now.addingTimeInterval(-12 * 60), grams: 6)]
        #expect(row(check) == "Carbs")
        check.sensorStart = now.addingTimeInterval(-9 * 3600)
        #expect(row(check) == "Carbs")

        check = steady()
        check.readings = readings { 150 - $0 * 1.4 }
        let last = check.readings[check.readings.count - 1]
        check.readings[check.readings.count - 1] = .init(at: last.at, mgdl: last.mgdl, direction: "FortyFiveUp")
        #expect(row(check) == "Moving")
        // What makes glucose move says more than that it moves.
        check.presets = [.init(kind: "Override", name: "Post Low", start: now.addingTimeInterval(-15 * 60))]
        #expect(row(check) == "Override")
        check.carbs = [.init(at: now.addingTimeInterval(-12 * 60), grams: 6)]
        #expect(row(check) == "Carbs")

        check = steady()
        check.readings = []
        #expect(row(check) == "No BG")
        check.readings = readings { _ in 62 }
        #expect(row(check) == "BG low")
        check.carbs = [.init(at: now.addingTimeInterval(-12 * 60), grams: 6)]
        #expect(row(check) == "BG low")
        check.readings = readings { _ in 262 }
        #expect(row(check) == "BG high")
    }

    /// Beside "Calibration" a longer text wraps the row to two lines on an iPhone.
    @Test(arguments: [
        "no recent CGM reading", "readings missing", "CGM outside 70-250 mg/dL", "glucose changing", "trend arrow not flat",
        "readings unstable", "no recent loop", "no insulin activity", "no forecast", "insulin acting strongly",
        "Trio expects glucose to move", "carbs eaten recently", "exercise", "override in its first 2 hours",
        "temp target in its first 2 hours", "new sensor",
    ])
    func infoRowReasonsAreShort(blocker: String) {
        let reason = CGMCalibrationOpportunity.shortReason(blocker, glucose: 110)
        #expect(reason != blocker)
        #expect(reason.count <= 8)
    }

    /// Scrubbing the graph checks a past time by the loop kept in the devicestatus history.
    @Test func pastLoopIsReadAsTheLatestOne() {
        var sample = DeviceStatusHistorySample(date: now.addingTimeInterval(-120).timeIntervalSince1970)
        sample.insulinActivity = 0.72 // U/h
        sample.isf = 100
        let flat = [Int](repeating: 110, count: 8)
        let curves: [String: [Int]] = ["IOB": [110, 100], "COB": flat, "ZT": [110, 90]]
        sample.forecast = DeviceStatusHistorySample.Forecast(start: sample.date, curves: curves)
        let past = CGMCalibrationInputs.Loop(sample)
        #expect(past.at == now.addingTimeInterval(-120))
        #expect(abs((past.activity ?? 0) - 0.012) < 0.000001) // U per minute
        #expect(past.isf == 100)
        #expect(past.forecastName == "COB")
        #expect(past.forecast == [Double](repeating: 110, count: 8))

        var check = steady()
        check.loop = past
        #expect(blockers(check) == ["insulin acting strongly"])
        sample.insulinActivity = 0.18
        check.loop = CGMCalibrationInputs.Loop(sample)
        #expect(blockers(check).isEmpty)
    }

    /// A check of a past time leaves out what came after it.
    @Test func pastCheckIgnoresWhatCameAfter() {
        var check = steady()
        for minutes in [5.0, 10.0, 15.0] {
            let at = now.addingTimeInterval(minutes * 60)
            check.readings.append(CGMCalibrationCheck.Reading(at: at, mgdl: 110 + minutes * 4, direction: "SingleUp"))
        }
        check.carbs = [.init(at: now.addingTimeInterval(5 * 60), grams: 30)]
        #expect(blockers(check).isEmpty)
    }

    @Test func infoRowUsesTheAlarmsSteadyFor() {
        var off = Alarm(type: .calibrationOpportunity)
        off.isEnabled = false
        off.persistentMinutes = 45
        var on = Alarm(type: .calibrationOpportunity)
        on.persistentMinutes = 30
        #expect(CGMCalibrationOpportunity.currentSteadyMinutes([]) == 20)
        #expect(CGMCalibrationOpportunity.currentSteadyMinutes([off]) == 45)
        #expect(CGMCalibrationOpportunity.currentSteadyMinutes([off, on]) == 30)
    }
}
