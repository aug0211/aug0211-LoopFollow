// LoopFollow
// CGMCalibrationTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct CGMCalibrationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func replyInfo(_ status: String, commandID: String = "C1", glucose: Any = 112, reason: String? = nil) -> [AnyHashable: Any] {
        var calibration: [String: Any] = ["status": status, "glucose": glucose, "measured_at": now.timeIntervalSince1970 - 60]
        if let reason { calibration["reason"] = reason }
        return ["command_type": "calibrate", "command_status": "success", "command_id": commandID, "calibration": calibration]
    }

    private func record(events: [CGMCalibrationEvent], sentAgo: TimeInterval = 60) -> CGMCalibrationRecord {
        CGMCalibrationRecord(commandID: "C1", glucose: 112, measuredAt: now.addingTimeInterval(-sentAgo), sentAt: now.addingTimeInterval(-sentAgo),
                             sentBy: "Dad", mmol: false, flags: [], events: events)
    }

    private func event(_ status: CGMCalibrationStatus, ago: TimeInterval, local: Bool = false, reason: String? = nil) -> CGMCalibrationEvent {
        CGMCalibrationEvent(status: status, at: now.addingTimeInterval(-ago), reason: reason, local: local)
    }

    // MARK: - Replies

    @Test func parsesTrioReply() throws {
        let reply = try #require(CGMCalibrationReply(userInfo: replyInfo("rejected", reason: "the value is too far from its own reading")))
        #expect(reply.commandID == "C1")
        #expect(reply.status == .rejected)
        #expect(reply.glucose == 112)
        #expect(reply.measuredAt == now.addingTimeInterval(-60))
        #expect(reply.reason == "the value is too far from its own reading")
    }

    @Test func ignoresOtherPushesAndRepliesWithoutCommandID() {
        #expect(CGMCalibrationReply(userInfo: ["command_type": "meal", "command_status": "success"]) == nil)
        var info = replyInfo("queued")
        info["command_id"] = ""
        #expect(CGMCalibrationReply(userInfo: info) == nil)
        #expect(CGMCalibrationReply(userInfo: replyInfo("sent")) == nil) // LoopFollow's own status
        #expect(CGMCalibrationReply(userInfo: replyInfo("bogus")) == nil)
    }

    // MARK: - Status

    @Test func finalAnswerWinsOverQueued() {
        let r = record(events: [event(.sent, ago: 60, local: true), event(.queued, ago: 55), event(.accepted, ago: 10)])
        #expect(r.status == .accepted)
        #expect(r.answerDue == nil)
    }

    @Test func queuedWaitsFifteenMinutesThenUnknown() {
        var r = record(events: [event(.sent, ago: 60, local: true), event(.queued, ago: 55)])
        #expect(r.status == .queued)
        #expect(r.answerDue == now.addingTimeInterval(-55 + 15 * 60))
        #expect(!r.expireIfOverdue(now: now))
        #expect(r.expireIfOverdue(now: now.addingTimeInterval(15 * 60)))
        #expect(r.status == .unknown)
        #expect(r.reason?.contains("15 minutes") == true)
    }

    @Test func noReplyAtAllIsUnknownAfterFifteenMinutes() {
        var r = record(events: [event(.sent, ago: 16 * 60, local: true)], sentAgo: 16 * 60)
        #expect(r.expireIfOverdue(now: now))
        #expect(r.reason == "Trio did not answer within 15 minutes.")
    }

    @Test func lateTrioAnswerReplacesLocalUnknown() {
        let r = record(events: [event(.sent, ago: 1000, local: true), event(.queued, ago: 990),
                                event(.unknown, ago: 90, local: true), event(.expired, ago: 30)])
        #expect(r.status == .expired)
    }

    @Test func sameReplyTwiceAddsNothing() {
        let r = record(events: [event(.sent, ago: 60, local: true), event(.queued, ago: 55)])
        #expect(!r.adds(event(.queued, ago: 50)))
        #expect(r.adds(event(.accepted, ago: 10)))
    }

    // MARK: - Alerts

    @Test func acceptedIsQuietAndFailuresAreProminentWithAdvice() {
        let r = record(events: [])
        let accepted = CGMCalibrationText.alert(.accepted, record: r, reason: nil)
        #expect(accepted.level == .passive)
        #expect(!accepted.sound)
        let rejected = CGMCalibrationText.alert(.rejected, record: r, reason: "the value is too far from its own reading")
        #expect(rejected.level == .timeSensitive)
        #expect(rejected.sound)
        #expect(rejected.body.hasPrefix("The sensor refused 112 mg/dL: the value is too far from its own reading."))
        #expect(rejected.body.contains("glucose is steady"))
        let refused = CGMCalibrationText.alert(.refused, record: r, reason: "the G7 is warming up; it takes calibrations after warmup.")
        #expect(refused.body == "Trio did not send 112 mg/dL to the sensor: the G7 is warming up; it takes calibrations after warmup. Try again after warmup.")
    }

    // MARK: - Finger sticks in Nightscout

    @Test func mbgEntriesLeaveTheReadings() {
        let entries = ManualGlucoseEntries.shared
        var stick = ShareGlucoseData(sgv: 112, date: now.timeIntervalSince1970 - 60, direction: nil)
        stick.type = "mbg"
        let reading = ShareGlucoseData(sgv: 120, date: now.timeIntervalSince1970, direction: "Flat")
        let readings = entries.keep(from: [reading, stick])
        #expect(readings.map(\.sgv) == [120])
        #expect(entries.entries == [ManualGlucoseEntries.Entry(date: now.addingTimeInterval(-60), mgdl: 112)])
        // Drawn once: as the calibration it belongs to, not as a BG check too.
        let calibration = record(events: [event(.queued, ago: 50)])
        #expect(entries.dots(besides: [], calibrations: [calibration]).isEmpty)
        #expect(entries.dots(besides: [], calibrations: []).map(\.sgv) == [112])
        _ = entries.keep(from: [])
    }

    // MARK: - Checks

    private func check(readings: [(ago: TimeInterval, mgdl: Double)] = [], direction: String? = "Flat",
                       loop: CGMCalibrationInputs.Loop? = nil, carbs: [CGMCalibrationInputs.Carb] = [],
                       presets: [CGMCalibrationCheck.Preset] = [], sensorStart: Date? = nil) -> CGMCalibrationCheck
    {
        let steady = readings.isEmpty ? stride(from: 30.0, through: 0, by: -5).map { (ago: $0 * 60, mgdl: 110.0) } : readings
        return CGMCalibrationCheck(
            readings: steady.sorted { $0.ago > $1.ago }.map {
                CGMCalibrationCheck.Reading(at: now.addingTimeInterval(-$0.ago), mgdl: $0.mgdl, direction: direction)
            },
            loop: loop, carbs: carbs, presets: presets, sensorStart: sensorStart, profileISF: 100, mmol: false
        )
    }

    private func ids(_ check: CGMCalibrationCheck, glucose: Int = 112, measuredAgo: TimeInterval = 60) -> [String] {
        check.flags(glucose: glucose, measuredAt: now.addingTimeInterval(-measuredAgo), now: now).map(\.id)
    }

    @Test func steadyGlucoseHasNoFlags() {
        #expect(ids(check()).isEmpty)
    }

    @Test func oldFingerStickBlocks() {
        let flags = check().flags(glucose: 112, measuredAt: now.addingTimeInterval(-6 * 60), now: now)
        #expect(flags.first?.id == "tooOld")
        #expect(flags.first?.blocks == true)
    }

    @Test func risingGlucoseFlagsChanging() {
        let rising = stride(from: 30.0, through: 0, by: -5).map { (ago: $0 * 60, mgdl: 150 - $0 * 1.4) }
        #expect(ids(check(readings: rising)).contains("changing"))
        #expect(ids(check(direction: "FortyFiveUp")).contains("changing"))
    }

    @Test func jumpsAndReversalsFlagUnstable() {
        let jump: [(ago: TimeInterval, mgdl: Double)] = [(ago: 900, mgdl: 110), (ago: 600, mgdl: 110), (ago: 300, mgdl: 122), (ago: 0, mgdl: 112)]
        #expect(ids(check(readings: jump)).contains("unstable"))
        #expect(CGMCalibrationCheck.reversals([110, 116, 110, 116, 110], threshold: 5) == 3)
        #expect(CGMCalibrationCheck.reversals([110, 112, 111, 113, 112], threshold: 5) == 0)
    }

    @Test func strongInsulinFlagsButIOBAloneDoesNot() {
        let strong = CGMCalibrationInputs.Loop(at: now.addingTimeInterval(-120), activity: 0.012, isf: 100, forecastName: nil, forecast: [])
        #expect(ids(check(loop: strong)).contains("insulin"))
        let weak = CGMCalibrationInputs.Loop(at: now.addingTimeInterval(-120), activity: 0.005, isf: 100, forecastName: nil, forecast: [])
        #expect(!ids(check(loop: weak)).contains("insulin"))
        let stale = CGMCalibrationInputs.Loop(at: now.addingTimeInterval(-16 * 60), activity: 0.05, isf: 100, forecastName: nil, forecast: [])
        #expect(!ids(check(loop: stale)).contains("insulin"))
        // An ISF uploaded in mmol/L reads as mg/dL by the profile's.
        let mmolISF = CGMCalibrationInputs.Loop(at: now.addingTimeInterval(-120), activity: 0.012, isf: 5.5, forecastName: nil, forecast: [])
        #expect(ids(check(loop: mmolISF)).contains("insulin"))
    }

    @Test func forecastOfFifteenInThirtyMinutesFlags() {
        let falling = CGMCalibrationInputs.Loop(at: now.addingTimeInterval(-60), activity: 0, isf: 100, forecastName: "UAM",
                                                forecast: [110, 108, 106, 103, 100, 97, 94, 92])
        #expect(ids(check(loop: falling)).contains("forecast"))
        let flat = CGMCalibrationInputs.Loop(at: now.addingTimeInterval(-60), activity: 0, isf: 100, forecastName: "UAM",
                                             forecast: [110, 110, 109, 109, 108, 108, 107])
        #expect(!ids(check(loop: flat)).contains("forecast"))
    }

    @Test func carbsByRecencyNotCOB() {
        #expect(ids(check(carbs: [.init(at: now.addingTimeInterval(-12 * 60), grams: 6)])).contains("carbs"))
        #expect(ids(check(carbs: [.init(at: now.addingTimeInterval(-60 * 60), grams: 30)])).contains("carbs"))
        #expect(!ids(check(carbs: [.init(at: now.addingTimeInterval(-60 * 60), grams: 10)])).contains("carbs"))
        #expect(!ids(check(carbs: [.init(at: now.addingTimeInterval(-100 * 60), grams: 60)])).contains("carbs"))
        let detail = check(carbs: [.init(at: now.addingTimeInterval(-12 * 60), grams: 6)])
            .flags(glucose: 112, measuredAt: now, now: now).first { $0.id == "carbs" }?.detail
        #expect(detail?.hasPrefix("6 g, 12 minutes ago.") == true)
    }

    @Test func fatProteinEquivalentsAreNotCarbsEaten() {
        let inputs = CGMCalibrationInputs.shared
        let fpu: [String: AnyObject] = ["eventType": "Carb Correction" as NSString, "carbs": 10 as NSNumber, "fat": 0 as NSNumber,
                                        "protein": 0 as NSNumber, "fpuID": "F1" as NSString, "created_at": "2027-01-15T08:00:00Z" as NSString]
        let meal: [String: AnyObject] = ["eventType": "Carb Correction" as NSString, "carbs": 30 as NSNumber, "fat": 12 as NSNumber,
                                         "protein": 20 as NSNumber, "fpuID": "F1" as NSString, "created_at": "2027-01-15T07:00:00Z" as NSString]
        inputs.recordCarbs([fpu, meal])
        #expect(inputs.carbs.map(\.grams) == [30])
        inputs.recordCarbs([])
    }

    @Test func exercisePresetFlags() {
        #expect(CGMCalibrationCheck.isExercise("Exercise"))
        #expect(CGMCalibrationCheck.isExercise("🏃‍♂️ Run"))
        #expect(CGMCalibrationCheck.isExercise("Soccer practice"))
        #expect(!CGMCalibrationCheck.isExercise("Sick day"))
        #expect(!CGMCalibrationCheck.isExercise("Work"))
        let soccer = CGMCalibrationCheck.Preset(kind: "Override", name: "Soccer", start: now.addingTimeInterval(-600))
        #expect(ids(check(presets: [soccer])).contains("exercise Override"))
    }

    @Test func overrideFlagsForItsFirstTwoHours() {
        func postLow(_ minutesAgo: Double) -> CGMCalibrationCheck {
            check(presets: [.init(kind: "Override", name: "Post Low", start: now.addingTimeInterval(-minutesAgo * 60))])
        }
        #expect(ids(postLow(15)) == ["preset Override"])
        #expect(ids(postLow(125)).isEmpty)
        let flag = postLow(15).flags(glucose: 112, measuredAt: now, now: now).first
        #expect(flag?.blocks == false)
        #expect(flag?.detail.hasPrefix("Override \"Post Low\" began 15 minutes ago.") == true)
    }

    @Test func gapRangeAndNewSensor() {
        // CGM 110: a finger stick of 140 is 21% off it.
        #expect(ids(check(), glucose: 140).contains("gap"))
        #expect(!ids(check(), glucose: 125).contains("gap"))
        // Below 100, more than 20 mg/dL apart.
        let low = stride(from: 30.0, through: 0, by: -5).map { (ago: $0 * 60, mgdl: 80.0) }
        #expect(ids(check(readings: low), glucose: 64).contains("range"))
        #expect(!ids(check(readings: low), glucose: 64).contains("gap"))
        #expect(ids(check(readings: low), glucose: 101).contains("gap"))
        #expect(ids(check(), glucose: 260).contains("range"))
        #expect(ids(check(sensorStart: now.addingTimeInterval(-9 * 3600))).contains("newSensor"))
        #expect(!ids(check(sensorStart: now.addingTimeInterval(-30 * 3600))).contains("newSensor"))
    }
}
