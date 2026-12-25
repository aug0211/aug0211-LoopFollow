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
