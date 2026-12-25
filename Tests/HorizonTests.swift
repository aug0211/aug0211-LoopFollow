// LoopFollow
// HorizonTests.swift

import CoreGraphics
import Foundation
@testable import LoopFollow
import SwiftUI
import Testing

/// The Horizon Home's own logic: the road's glucose at a time, the target a time falls under,
/// the camera's clipping, and the Garage's saved build.
struct HorizonTests {
    private func snapshot() -> HorizonSnapshot {
        var snap = HorizonSnapshot()
        snap.past = [.init(t: -10, v: 100), .init(t: -5, v: 110), .init(t: 0, v: 120)]
        snap.plan = [.init(t: 10, v: 140), .init(t: 30, v: 100)]
        snap.target = 100
        return snap
    }

    @Test("behind the marker the road is the readings, ahead it is the prediction")
    func roadValue() {
        let snap = snapshot()
        #expect(snap.value(at: -7.5) == 105)
        #expect(snap.value(at: 0) == 120)
        // From the newest reading to the first predicted point.
        #expect(snap.value(at: 5) == 130)
        #expect(snap.value(at: 20) == 120)
        // Past the end of the prediction the last value holds.
        #expect(snap.value(at: 90) == 100)
        #expect(snap.current == 120)
    }

    @Test("without a prediction there is no road ahead")
    func noPrediction() {
        var snap = snapshot()
        snap.plan = []
        #expect(snap.value(at: 5) == nil)
        #expect(snap.roadEnd == 0)
        #expect(snap.landing == nil)
    }

    @Test("a temp target sets the target while it runs, the profile's holds otherwise")
    func targets() {
        var snap = snapshot()
        snap.zones = [.init(kind: .tempTarget, t0: -5, t1: 30, target: 140, label: "", color: .green, due: false)]
        #expect(snap.targetValue(at: 0) == 140)
        #expect(snap.targetValue(at: 45) == 100)
        #expect(snap.activeRule?.kind == .tempTarget)
    }

    @Test("an override that has ended is not the active rule")
    func endedRule() {
        var snap = snapshot()
        snap.zones = [.init(kind: .overrideRule, t0: -40, t1: -5, target: nil, label: "Soccer", color: .purple, due: false)]
        #expect(snap.activeRule == nil)
    }

    @Test("the prediction's end is where it lands, never past the look-ahead")
    func landing() {
        var snap = snapshot()
        snap.lookAhead = 20
        #expect(snap.roadEnd == 20)
        #expect(snap.landing?.t == 20)
        #expect(snap.landing?.v == 120)
    }

    @Test("a point behind the camera is not drawn, and a line through it is cut")
    func clipping() {
        let camera = HorizonCamera(position: HorizonPoint(0, 0, 0), target: HorizonPoint(0, 0, 100), focal: 400, centerX: 200, centerY: 200)
        #expect(camera.project(HorizonPoint(0, 0, -10)) == nil)
        let ahead = camera.project(HorizonPoint(0, 0, 50))
        #expect(ahead?.point == CGPoint(x: 200, y: 200))
        #expect(camera.segment(HorizonPoint(0, 0, -20), HorizonPoint(0, 0, -10)) == nil)
        let cut = camera.segment(HorizonPoint(0, 0, -20), HorizonPoint(0, 0, 40))
        #expect(cut != nil)
        // A triangle with one corner behind the camera comes back as a quadrilateral.
        let shape = camera.polygon([HorizonPoint(-10, 0, 40), HorizonPoint(10, 0, 40), HorizonPoint(0, 0, -40)])
        #expect(shape.count == 4)
    }

    private func history(_ now: Date) -> BGChartModel {
        let model = BGChartModel()
        // A reading every five minutes, an hour each side of `now`, rising one a reading.
        model.bg = (0 ... 24).map { index in
            BGChartModel.BGPoint(date: now.addingTimeInterval(Double(index - 12) * 300), value: 100 + Double(index), color: .green)
        }
        return model
    }

    @Test("looking back, the road is the loop's path as it was, and what happened is a line of its own")
    func rewind() {
        let then = Date(timeIntervalSince1970: 1_800_000_000)
        var stored = HorizonHistory(liveNow: then.addingTimeInterval(3600))
        stored.curves[DeviceStatusHistorySample.Forecast.loopCurve] = [
            .init(t: -5, v: 111), .init(t: 5, v: 120), .init(t: 60, v: 150),
        ]
        let snap = HorizonSnapshot.make(model: history(then), meal: nil, mealDue: false, mealColor: .orange, now: then, lookAhead: 120, history: stored)
        #expect(snap.rewind)
        // The marker stands on the reading of that time, not on the newest one.
        #expect(snap.current == 112)
        #expect(snap.plan.map(\.v) == [120, 150])
        let actual = snap.alts.first(where: { $0.name == HorizonSnapshot.actualName })
        #expect(actual?.samples.count == 12)
        #expect(actual?.samples.first?.v == 113)
    }

    @Test("looking back at a reading with no stored forecast, the road is what happened")
    func rewindWithoutForecast() {
        let then = Date(timeIntervalSince1970: 1_800_000_000)
        let stored = HorizonHistory(liveNow: then.addingTimeInterval(1800))
        let snap = HorizonSnapshot.make(model: history(then), meal: nil, mealDue: false, mealColor: .orange, now: then, lookAhead: 120, history: stored)
        #expect(snap.plan.count == 6)
        #expect(snap.plan.last?.v == 118)
        #expect(snap.alts.isEmpty)
    }

    @Test("live, nothing is marked as looking back")
    func live() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let snap = HorizonSnapshot.make(model: history(now), meal: nil, mealDue: false, mealColor: .orange, now: now, lookAhead: 120)
        #expect(!snap.rewind)
        #expect(snap.alts.isEmpty)
    }

    @Test("the finger's place on the strip is a time: its right end the strip's end, its left three hours before")
    @MainActor
    func rewindStrip() {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(HorizonRewind.time(x: 388, width: 400, windowEnd: end) == end)
        #expect(HorizonRewind.time(x: 12, width: 400, windowEnd: end) == end.addingTimeInterval(-3 * 3600))
        #expect(HorizonRewind.time(x: -50, width: 400, windowEnd: end) == end.addingTimeInterval(-3 * 3600))
        #expect(HorizonRewind.time(x: 200, width: 400, windowEnd: end) == end.addingTimeInterval(-1.5 * 3600))
    }

    @Test("on the lock screen road now stands at the marker, and older is further left and smaller")
    func lockScreenRoad() {
        let geo = HorizonRoadGeometry(width: 300, height: 60, low: 70, high: 180, values: [100, 240])
        #expect(geo.scale(0) == 1)
        #expect(abs(geo.x(0) - 228) < 0.001)
        #expect(geo.x(-180) > 0)
        #expect(geo.x(-180) < geo.x(-60))
        #expect(geo.scale(-180) < geo.scale(-60))
        // The strip's right edge is a little ahead of now.
        #expect(geo.edgeMinutes > 15)
        #expect(abs(geo.x(geo.edgeMinutes) - 300) < 0.001)
        // Every value drawn, and both lines, are inside the strip where the marker stands.
        #expect(geo.y(0, 240) >= 0)
        #expect(geo.y(0, 70) <= 60)
        #expect(geo.y(0, 180) < geo.y(0, 70))
        // Behind the marker the same glucose is nearer the middle.
        #expect(abs(geo.y(-120, 240) - 30) < abs(geo.y(0, 240) - 30))
    }

    @Test("the Horizon style of the lock screen card is the Standard card")
    func lockScreenStyle() {
        #expect(LiveActivityStyle.horizon.usesStandardCard)
        #expect(LiveActivityStyle.standard.usesStandardCard)
        #expect(!LiveActivityStyle.slim.usesStandardCard)
        #expect(LiveActivityStyle(rawValue: "horizon") == .horizon)
    }

    @Test("a build survives being saved and read back, and counts its parts")
    func build() throws {
        var build = GarageBuild()
        #expect(build.partCount == 0)
        build.wing = .gt
        build.splitter = true
        build.frontEnd = "gt500"
        build.rimHex = 0x0B0C0E
        #expect(build.partCount == 4)
        let data = try JSONEncoder().encode(build)
        #expect(try JSONDecoder().decode(GarageBuild.self, from: data) == build)
    }

    @Test("every car in the Garage has its credit, and a front swap names a car that exists")
    func catalog() {
        #expect(GarageCatalog.cars.count == 9)
        #expect(Set(GarageCatalog.cars.map(\.id)).count == GarageCatalog.cars.count)
        for car in GarageCatalog.cars {
            #expect(!car.credit.author.isEmpty)
            #expect(URL(string: car.credit.url) != nil)
            #expect(car.length > 3)
            if let swap = car.frontSwap {
                #expect(GarageCatalog.cars.contains(where: { $0.id == swap.donorID }))
            }
        }
        #expect(GarageCatalog.car("no such car").id == GarageCatalog.defaultCarID)
    }
}
