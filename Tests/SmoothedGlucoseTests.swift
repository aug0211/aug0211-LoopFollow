// LoopFollow
// SmoothedGlucoseTests.swift

import Foundation
@testable import LoopFollow
import Testing

/// Trio's smoothed glucose: entries with and without rawSgv and sgvKind, the Urgent Low rule (the same
/// cases as LF Hub's UrgentLowTests, so the app and the hub agree), its defaults, and the Smooth Glucose
/// switch's state, pending and failure paths.
@Suite(.serialized)
struct SmoothedGlucoseTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Decoding

    private func decode(_ json: String) throws -> [ShareGlucoseData] {
        try JSONDecoder().decode([ShareGlucoseData].self, from: Data(json.utf8))
    }

    @Test func decodesTheNewFields() throws {
        let entries = try decode("""
        [{"sgv":61,"rawSgv":52,"sgvKind":"smoothed","date":1800000000000,"direction":"Flat"},
         {"sgv":70,"rawSgv":70.4,"sgvKind":"raw","date":1799999700000}]
        """)
        #expect(entries[0].sgv == 61)
        #expect(entries[0].rawSgv == 52)
        #expect(entries[0].sgvKind == "smoothed")
        #expect(entries[1].rawSgv == 70)
        #expect(entries[1].sgvKind == "raw")
    }

    @Test func entriesWithoutTheFields_AreRawWithTheirSgv() throws {
        let entries = try decode(#"[{"sgv":110,"date":1800000000000,"direction":"Flat"}]"#)
        #expect(entries[0].rawSgv == nil)
        #expect(entries[0].sgvKind == nil)
        let normalized = SmoothedGlucose.normalized(entries, fromHub: false)
        #expect(normalized[0].rawSgv == 110)
        #expect(normalized[0].sgvKind == nil)
        #expect(normalized[0].shownRawSgv == nil)
        // Without smoothing it is a raw reading; while Trio smooths it may be a copy of Share's smoothed value.
        #expect(normalized[0].knownRawSgv(smoothing: false) == 110)
        #expect(normalized[0].knownRawSgv(smoothing: true) == nil)
    }

    @Test func aBridgesCopyOfTriosEntry_IsDropped() throws {
        // Dates in seconds, as BGData has them by then.
        let entries = SmoothedGlucose.normalized(try decode("""
        [{"sgv":61,"date":1800000010},
         {"sgv":61,"rawSgv":52,"sgvKind":"smoothed","date":1800000000},
         {"sgv":75,"date":1799999400}]
        """), fromHub: false)
        #expect(entries.map(\.sgv) == [61, 75])
        #expect(entries[0].rawSgv == 52)
        // An older Trio's entries are all untagged: none is dropped.
        let old = SmoothedGlucose.normalized(try decode(#"[{"sgv":61,"date":1800000010},{"sgv":61,"date":1800000000}]"#), fromHub: false)
        #expect(old.count == 2)
    }

    @Test func aSmoothedEntryWithoutItsRawReading_LeavesItUnknown() throws {
        let entries = SmoothedGlucose.normalized(try decode("""
        [{"sgv":61,"sgvKind":"smoothed","date":1800000000000},
         {"sgv":72,"sgvKind":"raw_watch","date":1799999700000},
         {"sgv":64,"rawSgv":0,"sgvKind":"smoothed","date":1799999400000}]
        """), fromHub: false)
        #expect(entries[0].rawSgv == nil)
        #expect(entries[1].rawSgv == 72)
        #expect(entries[2].rawSgv == nil)
    }

    @Test func theHubsShareReadings_KeepTheirRawReadingUnknown() throws {
        // LF Hub writes rawSgv: null and no sgvKind for a Dexcom Share reading.
        let entries = SmoothedGlucose.normalized(try decode(#"[{"sgv":63,"rawSgv":null,"date":1800000000000}]"#), fromHub: true)
        #expect(entries[0].rawSgv == nil)
        // The same entry straight from Nightscout is raw.
        #expect(SmoothedGlucose.normalized(entries, fromHub: false)[0].rawSgv == 63)
    }

    @Test func theReadingKeepsItsRawValueWhenRebuilt() {
        var fetched = ShareGlucoseData(sgv: 61, date: 100, direction: "Flat")
        fetched.rawSgv = 52
        fetched.sgvKind = "smoothed"
        let rebuilt = ShareGlucoseData(sgv: 61, date: 100, direction: "Flat").withRaw(of: fetched)
        #expect(rebuilt.rawSgv == 52)
        #expect(rebuilt.shownRawSgv == 52)
    }

    // MARK: Whether Trio smooths

    private func reading(_ sgv: Int, raw: Int?, kind: String?, minutesAgo: Double) -> ShareGlucoseData {
        var r = ShareGlucoseData(sgv: sgv, date: now.timeIntervalSince1970 - minutesAgo * 60, direction: "Flat")
        r.rawSgv = raw
        r.sgvKind = kind
        return r
    }

    @Test func smoothingIsOn_FromTheDevicestatusOrRecentSmoothedReadings() {
        let t = now.timeIntervalSince1970
        let raw = [reading(100, raw: 100, kind: "raw", minutesAgo: 0)]
        #expect(!SmoothedGlucose.isActive(readings: raw, report: nil, now: t))
        #expect(SmoothedGlucose.isActive(readings: raw, report: SmoothingReport(smoothGlucose: true, at: now, receivedAt: now), now: t))
        #expect(!SmoothedGlucose.isActive(readings: raw, report: SmoothingReport(smoothGlucose: false, at: now, receivedAt: now), now: t))
        // A devicestatus read before a relaunch still counts, for a day.
        let earlier = now.addingTimeInterval(-23 * 3600)
        #expect(SmoothedGlucose.isActive(readings: [], report: SmoothingReport(smoothGlucose: true, at: earlier, receivedAt: earlier), now: t))
        let dayOld = now.addingTimeInterval(-25 * 3600)
        #expect(!SmoothedGlucose.isActive(readings: [], report: SmoothingReport(smoothGlucose: true, at: dayOld, receivedAt: dayOld), now: t))
        let recent = [reading(100, raw: 96, kind: "smoothed", minutesAgo: 20), reading(100, raw: nil, kind: nil, minutesAgo: 0)]
        #expect(SmoothedGlucose.isActive(readings: recent, report: SmoothingReport(smoothGlucose: false, at: now, receivedAt: now), now: t))
        let old = [reading(100, raw: 96, kind: "smoothed", minutesAgo: 31), reading(100, raw: 100, kind: "raw", minutesAgo: 0)]
        #expect(!SmoothedGlucose.isActive(readings: old, report: nil, now: t))
    }

    // MARK: Raw BG row

    private func rows(rawBGShown: Bool) -> [InfoDisplayItem] {
        [InfoDisplayItem(type: .iob, isVisible: true, coloring: InfoColoring()),
         InfoDisplayItem(type: .smoothedBG, isVisible: rawBGShown, coloring: InfoColoring())]
    }

    @Test func theRawBGRowShowsWhenSmoothingTurnsOn_AndHidesWhenItTurnsOff() throws {
        let shown = SmoothedGlucose.followingSmoothing(rows(rawBGShown: false), follows: false, on: true)
        #expect(try #require(shown.items).isVisible(.smoothedBG))
        #expect(shown.follows == true)
        let hidden = SmoothedGlucose.followingSmoothing(rows(rawBGShown: true), follows: true, on: false)
        #expect(try #require(hidden.items).isVisible(.smoothedBG) == false)
        #expect(hidden.follows == false)
        // The first time smoothing is seen on, the row shows too.
        #expect(try #require(SmoothedGlucose.followingSmoothing(rows(rawBGShown: false), follows: nil, on: true).items).isVisible(.smoothedBG))
    }

    @Test func theUsersChoiceBetweenTurns_Stands() {
        // Hidden by the user while smoothing stays on: no change on the next readings, or after a relaunch.
        let kept = SmoothedGlucose.followingSmoothing(rows(rawBGShown: false), follows: true, on: true)
        #expect(kept.items == nil)
        #expect(kept.follows == true)
        // The first time smoothing is seen off, the row hides: it would only repeat the main BG.
        let first = SmoothedGlucose.followingSmoothing(rows(rawBGShown: true), follows: nil, on: false)
        #expect(first.items?.isVisible(.smoothedBG) == false)
        #expect(first.follows == false)
    }

    // MARK: Urgent Low rule

    private func urgent(_ below: Double = 55, useRaw: Bool = true, persistent: Int? = nil, rising: Bool = false) -> Alarm {
        var alarm = Alarm.low(belowBG: below, persistentMinutes: persistent)
        alarm.name = "Urgent Low"
        alarm.useRawBG = useRaw
        alarm.suppressIfRising = rising
        return alarm
    }

    /// Readings oldest first at 5-minute spacing, the newest a minute ago, each with its raw value (nil: unknown).
    private func data(_ sgv: [Int], _ raw: [Int?], smoothing: Bool = true, mmol: Bool = false) -> AlarmData {
        let readings = sgv.indices.map { i in
            GlucoseValue(sgv: sgv[i], date: now.addingTimeInterval(-60 - Double(sgv.count - 1 - i) * 300), rawSgv: raw[i])
        }
        var d = AlarmData.withGlucose(readings: readings)
        d.mmol = mmol
        d.smoothingOn = smoothing
        return d
    }

    private func fires(_ alarm: Alarm, _ d: AlarmData) -> Bool {
        LowBGCondition().evaluate(alarm: alarm, data: d, now: now)
    }

    @Test func firesOnTheRawReading_WhileTheSmoothedValueIsAboveTheLimit() {
        let alarm = urgent()
        let d = data([70, 61], [66, 52])
        #expect(fires(alarm, d))
        #expect(UrgentLowRule.body(alarm: alarm, data: d) == "Urgent Low: raw 52, smoothed 61")
        #expect(UrgentLowRule.bodies[alarm.id] == "Urgent Low: raw 52, smoothed 61")
        #expect(!fires(urgent(useRaw: false), d))
    }

    @Test func firesOnTheSmoothedValue_WhileTheRawReadingIsAboveTheLimit() {
        let alarm = urgent()
        let d = data([70, 54], [66, 58])
        #expect(fires(alarm, d))
        #expect(UrgentLowRule.body(alarm: alarm, data: d) == "Urgent Low: raw 58, smoothed 54")
    }

    @Test func rawUnavailable_ChecksTheSmoothedValueAgainstALimit10Higher() {
        let alarm = urgent()
        #expect(fires(alarm, data([70, 63], [66, nil])))
        #expect(UrgentLowRule.body(alarm: alarm, data: data([70, 63], [66, nil]))
            == "Urgent Low: smoothed 63, raw BG unavailable, limit raised by 10 mg/dL")
        #expect(fires(alarm, data([70, 65], [66, nil])))
        #expect(!fires(alarm, data([70, 66], [66, nil])))
        // The raw reading before the newest one does not count: only the smoothed values are checked.
        #expect(!fires(alarm, data([70, 66], [40, nil])))
    }

    @Test func rawUnavailable_InMmol_RaisesTheLimitBy0Point6() {
        // 55 mg/dL reads 3.1 mmol/L; raised by 0.6 it is 3.7, which 66 and 67 mg/dL read as, and 68 does not.
        let alarm = urgent()
        #expect(fires(alarm, data([80, 66], [80, nil], mmol: true)))
        #expect(UrgentLowRule.body(alarm: alarm, data: data([80, 66], [80, nil], mmol: true))
            == "Urgent Low: smoothed 3.7, raw BG unavailable, limit raised by 0.6 mmol/L")
        #expect(fires(alarm, data([80, 67], [80, nil], mmol: true)))
        #expect(!fires(alarm, data([80, 68], [80, nil], mmol: true)))
    }

    @Test func withoutSmoothing_AnUnknownRawReadingRaisesNothing() {
        let alarm = urgent()
        #expect(!fires(alarm, data([70, 60], [nil, nil], smoothing: false)))
        #expect(fires(alarm, data([70, 55], [nil, nil], smoothing: false)))
        #expect(UrgentLowRule.body(alarm: alarm, data: data([70, 55], [nil, nil], smoothing: false)) == nil)
    }

    @Test(arguments: [[90, 78], [90, 85], [60, 56, 54], [50, 52], [70, 0]])
    func anOlderTrio_FiresExactlyAsAPlainLowAlarm(sgv: [Int]) {
        // An older Trio uploads no rawSgv or sgvKind: each raw reading is its sgv, and smoothing is off.
        let d = data(sgv, sgv.map { Optional($0) }, smoothing: false)
        for (persistent, rising) in [(nil, false), (10, false), (nil, true)] as [(Int?, Bool)] {
            let withRule = fires(urgent(80, persistent: persistent, rising: rising), d)
            let plain = fires(urgent(80, useRaw: false, persistent: persistent, rising: rising), d)
            #expect(withRule == plain)
        }
    }

    @Test func theRawCheck_KeepsTheAlarmsPersistence() {
        #expect(fires(urgent(persistent: 10), data([70, 62, 61], [66, 53, 52])))
        #expect(!fires(urgent(persistent: 10), data([70, 62, 61], [66, 60, 52])))
    }

    @Test func useRawBG_IsReadAndWritten_AndAbsentStaysUnset() throws {
        let alarm = urgent()
        let decoded = try JSONDecoder().decode(Alarm.self, from: JSONEncoder().encode(alarm))
        #expect(decoded.useRawBG == true)
        let plain = Alarm(type: .low)
        let json = try JSONEncoder().encode(plain)
        #expect(!String(decoding: json, as: UTF8.self).contains("useRawBG"))
        #expect(try JSONDecoder().decode(Alarm.self, from: json).useRawBG == nil)
    }

    // MARK: Defaults and LF Hub

    @Test func theRuleStartsOnForTheLowestLowAlarm() throws {
        var low = Alarm.low(belowBG: 70)
        low.name = "Low glucose"
        var urgentLow = Alarm.low(belowBG: 54)
        urgentLow.name = "Urgent low"
        let assigned = try #require(UrgentLowRule.withDefaults([Alarm(type: .high), low, urgentLow]))
        #expect(assigned[1].useRawBG == false)
        #expect(assigned[2].useRawBG == true)
        #expect(assigned[0].useRawBG == nil)
        // Once any Low alarm says, the user's choices stand.
        #expect(UrgentLowRule.withDefaults(assigned) == nil)
        var allOff = assigned
        allOff[2].useRawBG = false
        #expect(UrgentLowRule.withDefaults(allOff) == nil)
        #expect(UrgentLowRule.withDefaults([Alarm(type: .high)]) == nil)
    }

    @Test func theDefaultSkipsALowAlarmThatIsOff() throws {
        var off = Alarm.low(belowBG: 50)
        off.isEnabled = false
        let on = Alarm.low(belowBG: 60)
        let assigned = try #require(UrgentLowRule.withDefaults([off, on]))
        #expect(assigned[0].useRawBG == false)
        #expect(assigned[1].useRawBG == true)
    }

    @Test func anOlderHub_LeavesTheRuleToThisApp() {
        let alarm = urgent()
        #expect(UrgentLowRule.checkedHere(alarm, hubAPI: 2))
        #expect(!UrgentLowRule.checkedHere(alarm, hubAPI: 3))
        #expect(!UrgentLowRule.checkedHere(urgent(useRaw: false), hubAPI: 2))
        #expect(HubClient.alarmsCheckedHere([alarm], hubAPI: 2).count == 1)
        #expect(HubClient.alarmsCheckedHere([alarm], hubAPI: 3).isEmpty)
    }

    // MARK: Smooth Glucose switch

    @Test func theSwitchShowsTheStateOfAFreshDevicestatusOnly() {
        #expect(SmoothingRemote.knownState(SmoothingReport(smoothGlucose: true, at: now.addingTimeInterval(-60)), now: now) == true)
        #expect(SmoothingRemote.knownState(SmoothingReport(smoothGlucose: false, at: now.addingTimeInterval(-14 * 60)), now: now) == false)
        #expect(SmoothingRemote.knownState(SmoothingReport(smoothGlucose: true, at: now.addingTimeInterval(-16 * 60)), now: now) == nil)
        #expect(SmoothingRemote.knownState(SmoothingReport(smoothGlucose: nil, at: now), now: now) == nil)
        #expect(SmoothingRemote.knownState(SmoothingReport(smoothGlucose: true, at: nil), now: now) == nil)
        #expect(SmoothingRemote.knownState(nil, now: now) == nil)
    }

    private func reply(_ id: String, status: String, smoothing: Bool?) -> [AnyHashable: Any] {
        var info: [AnyHashable: Any] = ["command_type": "set_smoothing", "command_id": id, "command_status": status]
        if let smoothing { info["smoothing"] = smoothing }
        return info
    }

    @MainActor
    @Test func aSuccessfulReply_WaitsForTheDevicestatus() {
        let remote = SmoothingRemote.shared
        let sent = Date()
        remote.begin(enabled: true, commandID: "cmd-1", now: sent)
        #expect(remote.phase == .sending(target: true))
        #expect(remote.shownState(SmoothingReport(smoothGlucose: false, at: sent)) == true)
        remote.noteReply(reply("other", status: "success", smoothing: true))
        #expect(remote.phase == .sending(target: true))
        remote.noteReply(reply("cmd-1", status: "success", smoothing: true))
        guard case .confirming(target: true, repliedAt: _) = remote.phase else {
            Issue.record("expected confirming, got \(remote.phase)")
            return
        }
        remote.check(SmoothingReport(smoothGlucose: true, at: Date()))
        #expect(remote.phase == .idle)
    }

    @MainActor
    @Test func aFailedReply_ShowsTheReason() {
        let remote = SmoothingRemote.shared
        remote.begin(enabled: true, commandID: "cmd-2")
        var info = reply("cmd-2", status: "failed", smoothing: false)
        info["aps"] = ["alert": ["body": "Smoothing needs a CGM that reports every 5 minutes"]]
        remote.noteReply(info)
        #expect(remote.phase == .failed(message: "Smoothing needs a CGM that reports every 5 minutes"))
        // The switch is back to Trio's setting.
        #expect(remote.shownState(SmoothingReport(smoothGlucose: false, at: Date())) == false)
    }

    @MainActor
    @Test func aReplyWithTheOtherState_Fails() {
        let remote = SmoothingRemote.shared
        remote.begin(enabled: false, commandID: "cmd-3")
        remote.noteReply(reply("cmd-3", status: "success", smoothing: true))
        #expect(remote.phase == .failed(message: "Trio replied that smoothing is on."))
    }

    @MainActor
    @Test func aFreshDevicestatus_ConfirmsWithoutTheReply() {
        let remote = SmoothingRemote.shared
        let sent = Date()
        remote.begin(enabled: true, commandID: "cmd-4", now: sent)
        // Older than the command: says nothing about it.
        remote.check(SmoothingReport(smoothGlucose: true, at: sent.addingTimeInterval(-30)))
        #expect(remote.phase == .sending(target: true))
        remote.check(SmoothingReport(smoothGlucose: true, at: sent.addingTimeInterval(30)))
        #expect(remote.phase == .idle)
    }

    @MainActor
    @Test func aSuccessWithoutTheState_IsTakenAsTheStateAskedFor() {
        let remote = SmoothingRemote.shared
        remote.begin(enabled: false, commandID: "cmd-6")
        remote.noteReply(reply("cmd-6", status: "success", smoothing: nil))
        guard case .confirming(target: false, repliedAt: _) = remote.phase else {
            Issue.record("expected confirming, got \(remote.phase)")
            return
        }
    }

    @MainActor
    @Test func aStatusAfterTheTimeout_ClearsTheError() {
        let remote = SmoothingRemote.shared
        let sent = Date()
        remote.begin(enabled: true, commandID: "cmd-7", now: sent)
        remote.expireForTesting()
        #expect(remote.phase == .failed(message: "No reply from Trio within 2 minutes. Trio's smoothing is as its latest status shows."))
        remote.check(SmoothingReport(smoothGlucose: true, at: sent.addingTimeInterval(200)))
        #expect(remote.phase == .idle)
    }

    @MainActor
    @Test func aReplyAfterTheTimeout_StillCounts() {
        let remote = SmoothingRemote.shared
        remote.begin(enabled: true, commandID: "cmd-8")
        remote.expireForTesting()
        remote.noteReply(reply("cmd-8", status: "success", smoothing: true))
        guard case .confirming(target: true, repliedAt: _) = remote.phase else {
            Issue.record("expected confirming, got \(remote.phase)")
            return
        }
    }

    @MainActor
    @Test func aDevicestatusThatContradictsTheReply_Fails() {
        let remote = SmoothingRemote.shared
        remote.begin(enabled: true, commandID: "cmd-5")
        remote.noteReply(reply("cmd-5", status: "success", smoothing: true))
        remote.check(SmoothingReport(smoothGlucose: false, at: Date().addingTimeInterval(60)))
        #expect(remote.phase == .failed(message: "Trio replied that smoothing is on, but its latest status says off."))
    }
}
