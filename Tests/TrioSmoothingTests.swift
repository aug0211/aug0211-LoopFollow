// LoopFollow
// TrioSmoothingTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct TrioSmoothingTests {
    /// Real readings and Trio's loops on them; Trio's smoothing went on after the first loop.
    private let base: TimeInterval = 1_800_000_000
    private var readings: [TrioSmoothing.Reading] {
        [290, 287, 257, 239, 216].enumerated().map { TrioSmoothing.Reading(date: base + Double($0.offset) * 300, sgv: $0.element) }
    }

    private var trioLoops: [TrioSmoothing.Loop] {
        [290, 289, 274, 257, 235].enumerated().map { TrioSmoothing.Loop(date: base + Double($0.offset) * 300 + 9, bg: Double($0.element)) }
    }

    private var now: Date { Date(timeIntervalSince1970: base + 4 * 300 + 30) }

    @Test("each reading takes the BG Trio uploaded with the loop that ran on it")
    func loopValues() {
        #expect(TrioSmoothing.loopValues(readings: readings, loops: trioLoops) == [290, 289, 274, 257, 235])
    }

    @Test("readings show Trio's values, with the arrow of their slope")
    func shown() {
        let shown = TrioSmoothing.shown(readings: readings, loops: trioLoops, now: now)
        #expect(shown.map { $0?.sgv } == [290, 289, 274, 257, 235])
        #expect(shown.last??.direction == "DoubleDown")
        #expect(shown.first??.direction == nil)
    }

    @Test("the newest reading waits for Trio's loop, then shows raw if Trio is not looping")
    func newestWaits() {
        let loops = Array(trioLoops.dropLast())
        let waiting = TrioSmoothing.shown(readings: readings, loops: loops, now: now)
        #expect(waiting.last! == nil)
        #expect(TrioSmoothing.newest(readings: readings, loops: loops, now: now)?.reading.sgv == 257)
        let later = Date(timeIntervalSince1970: base + 4 * 300 + TrioSmoothing.loopWait + 1)
        #expect(TrioSmoothing.newest(readings: readings, loops: loops, now: later)?.reading.sgv == 216)
    }

    @Test("the newest reading shows Trio's value, arrow and change")
    func newest() {
        let newest = TrioSmoothing.newest(readings: readings, loops: trioLoops, now: now)
        #expect(newest?.reading.sgv == 235)
        #expect(newest?.delta == -22)
        #expect(newest?.direction == "DoubleDown")
    }

    @Test("a copy of a reading that Trio passed over is left out")
    func passedOver() {
        var input = readings
        input.insert(TrioSmoothing.Reading(date: base + 2 * 300 - 20, sgv: 256), at: 2)
        let shown = TrioSmoothing.shown(readings: input, loops: trioLoops, now: now)
        #expect(shown[2] == nil)
        #expect(shown[3]?.sgv == 274)
    }

    @Test("finger sticks keep their value; a loop after one is not taken for the reading before")
    func manual() {
        var input = readings
        input.append(TrioSmoothing.Reading(date: base + 4 * 300 + 5, sgv: 100, isManual: true))
        let values = TrioSmoothing.loopValues(readings: input, loops: trioLoops)
        #expect(values[5] == nil)
        #expect(values[4] == nil)
    }

    @Test("smoothing is on once 3 of the last 12 loops ran on another value than the reading")
    func detectsOn() {
        #expect(TrioSmoothing.smoothing(loops: trioLoops, readings: readings, now: now) == true)
        let rawLoops = readings.map { TrioSmoothing.Loop(date: $0.date + 9, bg: Double($0.sgv)) }
        #expect(TrioSmoothing.smoothing(loops: rawLoops, readings: readings, now: now) == nil)
    }

    private func day(_ count: Int) -> [TrioSmoothing.Reading] {
        (0 ..< count).map { TrioSmoothing.Reading(date: base + Double($0) * 300, sgv: 100 + ($0 * 7) % 40) }
    }

    @Test("8 loops on the raw value, or 1 off in 12, mean smoothing is off")
    func detectsOff() {
        let input = day(12)
        let later = Date(timeIntervalSince1970: base + 11 * 300 + 30)
        var loops = input.map { TrioSmoothing.Loop(date: $0.date + 9, bg: Double($0.sgv)) }
        #expect(TrioSmoothing.smoothing(loops: loops, readings: input, now: later) == false)
        loops[9].bg += 1
        #expect(TrioSmoothing.smoothing(loops: loops, readings: input, now: later) == false)
        loops[10].bg += 1
        #expect(TrioSmoothing.smoothing(loops: loops, readings: input, now: later) == nil)
    }

    @Test("without recent loops nothing is decided")
    func noLoops() {
        let later = Date(timeIntervalSince1970: base + 3 * 3600)
        #expect(TrioSmoothing.smoothing(loops: trioLoops, readings: readings, now: later) == nil)
        #expect(TrioSmoothing.smoothing(loops: [], readings: readings, now: now) == nil)
    }

    @Test("Trio's loops are read from Nightscout's devicestatus")
    func parse() {
        let json = """
        [{"device": "Trio", "created_at": "2026-12-18T21:35:21.000Z",
          "openaps": {"suggested": {"bg": 235, "timestamp": "2026-12-18T21:35:20.123Z"}}},
         {"device": "Loop", "created_at": "2026-12-18T21:30:21Z", "openaps": {"suggested": {"bg": 200}}},
         {"device": "Trio", "created_at": "2026-12-18T21:30:18Z", "openaps": {"enacted": {"bg": 257}}}]
        """
        let loops = TrioSmoothing.loops(fromDeviceStatus: Data(json.utf8))
        #expect(loops.map(\.bg) == [235, 257])
        #expect(loops.first.map { Int($0.date) } == 1_797_629_720)
    }

    @Test("arrows follow the slope per minute, as in Nightscout")
    func arrows() {
        let older = TrioSmoothing.Reading(date: 0, sgv: 100)
        func arrow(_ delta: Int) -> String? {
            TrioSmoothing.direction(from: older, to: TrioSmoothing.Reading(date: 300, sgv: 100 + delta))
        }
        #expect(arrow(0) == "Flat")
        #expect(arrow(-5) == "FortyFiveDown")
        #expect(arrow(15) == "SingleUp")
        #expect(arrow(-20) == "DoubleDown")
        #expect(TrioSmoothing.direction(from: older, to: TrioSmoothing.Reading(date: 1200, sgv: 100)) == nil)
    }
}
