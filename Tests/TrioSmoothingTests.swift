// LoopFollow
// TrioSmoothingTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct TrioSmoothingTests {
    private func readings(_ values: [Int], times: [TimeInterval]) -> [TrioSmoothing.Reading] {
        zip(times, values).map { TrioSmoothing.Reading(date: 1_800_000_000 + $0, sgv: $1) }
    }

    /// Thirty real readings; the 4:20 PM one (raw 287) is the one Trio's loop ran on as 289.
    private let realValues = [271, 248, 235, 229, 225, 238, 240, 238, 228, 222, 226, 223, 239, 264, 288,
                              303, 316, 301, 284, 285, 283, 290, 295, 292, 286, 294, 290, 290, 287, 257]
    private let realTimes: [TimeInterval] = [0, 300, 600, 901, 1200, 1500, 1800, 2101, 2401, 2700, 3000, 3301, 3601, 3901, 4200,
                                             4501, 4800, 5100, 5400, 5700, 6000, 6301, 6601, 6900, 7201, 7500, 7800, 8101, 8401, 8701]

    @Test("smooths real readings as Trio does")
    func realReadings() {
        let smoothed = TrioSmoothing.smoothed(readings(realValues, times: realTimes))
        #expect(smoothed == [271, 253, 236, 226, 221, 227, 235, 240, 238, 231, 226, 222, 227, 245, 270,
                             295, 316, 318, 306, 291, 280, 278, 284, 289, 291, 294, 294, 292, 289, 273])
    }

    @Test("the order given does not matter")
    func order() {
        let forward = TrioSmoothing.smoothed(readings(realValues, times: realTimes))
        let backward = TrioSmoothing.smoothed(Array(readings(realValues, times: realTimes).reversed()))
        #expect(backward == Array(forward.reversed()))
    }

    @Test("after a gap of 12 minutes or more, fewer than 4 readings stay raw")
    func gap() {
        let times: [TimeInterval] = [0, 300, 600, 900, 1200, 1500, 2700, 3000, 3300]
        let values = [100, 104, 110, 118, 124, 131, 150, 152, 149]
        #expect(TrioSmoothing.smoothed(readings(values, times: times)) == [100, 103, 108, 114, 121, 128, 150, 152, 149])
        #expect(TrioSmoothing.smoothed(readings(values + [147], times: times + [3600]))
            == [100, 103, 108, 114, 121, 128, 150, 152, 151, 149])
    }

    @Test("finger sticks keep their value and are left out of smoothing")
    func manual() {
        var input = readings(realValues, times: realTimes)
        input.insert(TrioSmoothing.Reading(date: 1_800_000_000 + 4300, sgv: 400, isManual: true), at: 15)
        var smoothed = TrioSmoothing.smoothed(input)
        #expect(smoothed.remove(at: 15) == 400)
        #expect(smoothed == TrioSmoothing.smoothed(readings(realValues, times: realTimes)))
    }

    @Test("a reading within 3.5 minutes of the one before takes its value")
    func tooFrequent() {
        var input = readings(realValues, times: realTimes)
        input.append(TrioSmoothing.Reading(date: 1_800_000_000 + 8701 + 60, sgv: 200))
        let smoothed = TrioSmoothing.smoothed(input)
        #expect(smoothed.last == 273)
    }

    @Test("each smoothed reading gets the arrow of its smoothed slope")
    func smoothedArrows() {
        let result = TrioSmoothing.smoothedWithArrows(readings(realValues, times: realTimes))
        #expect(result.last?.sgv == 273)
        #expect(result.last?.direction == "SingleDown")
        #expect(result.first?.direction == nil)
    }

    @Test("arrows follow the slope per minute, as in Nightscout")
    func arrows() {
        let older = TrioSmoothing.Reading(date: 0, sgv: 100)
        func arrow(_ delta: Int) -> String? {
            TrioSmoothing.direction(from: older, to: TrioSmoothing.Reading(date: 300, sgv: 100 + delta))
        }
        #expect(arrow(0) == "Flat")
        #expect(arrow(5) == "Flat")
        #expect(arrow(-5) == "FortyFiveDown")
        #expect(arrow(8) == "FortyFiveUp")
        #expect(arrow(-12) == "SingleDown")
        #expect(arrow(15) == "SingleUp")
        #expect(arrow(-20) == "DoubleDown")
        #expect(TrioSmoothing.direction(from: older, to: TrioSmoothing.Reading(date: 1200, sgv: 100)) == nil)
    }

    private func loops(_ bgs: [Double], readings: [TrioSmoothing.Reading]) -> [TrioSmoothing.Loop] {
        zip(readings, bgs).map { TrioSmoothing.Loop(date: $0.date + 6, bg: $1) }
    }

    @Test("smoothing is on once 3 of the last 12 loops ran on another value than the reading")
    func detectsOn() {
        let now = Date(timeIntervalSince1970: 1_800_000_000 + 8701 + 30)
        let input = readings(realValues, times: realTimes)
        var bgs = input.map { Double($0.sgv) }
        #expect(TrioSmoothing.smoothing(loops: loops(bgs, readings: input), readings: input, now: now) == false)
        bgs[27] += 2
        bgs[28] += 2
        #expect(TrioSmoothing.smoothing(loops: loops(bgs, readings: input), readings: input, now: now) == nil)
        bgs[29] += 16
        #expect(TrioSmoothing.smoothing(loops: loops(bgs, readings: input), readings: input, now: now) == true)
        let smoothed = TrioSmoothing.smoothed(input).map(Double.init)
        #expect(TrioSmoothing.smoothing(loops: loops(smoothed, readings: input), readings: input, now: now) == true)
    }

    @Test("one reading a point off, as another uploader's copy can be, leaves smoothing off")
    func oneOff() {
        let now = Date(timeIntervalSince1970: 1_800_000_000 + 8701 + 30)
        let input = readings(realValues, times: realTimes)
        var bgs = input.map { Double($0.sgv) }
        bgs[22] += 1
        #expect(TrioSmoothing.smoothing(loops: loops(bgs, readings: input), readings: input, now: now) == false)
    }

    @Test("without recent loops nothing is decided")
    func noLoops() {
        let input = readings(realValues, times: realTimes)
        let later = Date(timeIntervalSince1970: 1_800_000_000 + 8701 + 3 * 3600)
        let bgs = input.map { Double($0.sgv) }
        #expect(TrioSmoothing.smoothing(loops: loops(bgs, readings: input), readings: input, now: later) == nil)
        #expect(TrioSmoothing.smoothing(loops: [], readings: input) == nil)
    }
}
