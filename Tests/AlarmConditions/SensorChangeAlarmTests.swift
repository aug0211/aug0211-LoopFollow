// LoopFollow
// SensorChangeAlarmTests.swift

import Foundation
@testable import LoopFollow
import Testing

/// The rate alarms after Trio changed the Dexcom G6 sensor it loops from: the step from one sensor to
/// the other is no drop and no rise, however large it is.
struct SensorChangeAlarmTests {
    /// Readings five minutes apart ending now, the last `ofNewSensor` of them from the sensor Trio
    /// changed to.
    private func data(_ sgvs: [Int], ofNewSensor: Int?) -> AlarmData {
        var data = AlarmData.withReadings(sgvs)
        if let ofNewSensor {
            let firstNew = data.bgReadings[sgvs.count - ofNewSensor].date
            data.sensorChangedAt = firstNew.addingTimeInterval(-299)
        }
        return data
    }

    @Test("a step down from one sensor to the other is no fast drop")
    func noFastDropAcrossTheChange() {
        let alarm = Alarm.fastDrop(delta: 15, window: 1)
        // The new sensor reads 40 lower than the old one did.
        #expect(!FastDropCondition().evaluate(alarm: alarm, data: data([150, 151, 111], ofNewSensor: 1), now: .init()))
        // The same step within one sensor is one.
        #expect(FastDropCondition().evaluate(alarm: alarm, data: data([150, 151, 111], ofNewSensor: nil), now: .init()))
        // So is a drop of the new sensor's own, from its second reading on.
        #expect(FastDropCondition().evaluate(alarm: alarm, data: data([150, 151, 111, 95], ofNewSensor: 2), now: .init()))
    }

    @Test("a window that reaches back across the change cannot make a fast drop")
    func noFastDropWithTheChangeInTheWindow() {
        let alarm = Alarm.fastDrop(delta: 15, window: 3)
        #expect(!FastDropCondition().evaluate(alarm: alarm, data: data([170, 150, 130, 110], ofNewSensor: 2), now: .init()))
        #expect(FastDropCondition().evaluate(alarm: alarm, data: data([170, 150, 130, 110], ofNewSensor: 4), now: .init()))
        #expect(FastDropCondition().evaluate(alarm: alarm, data: data([170, 150, 130, 110], ofNewSensor: nil), now: .init()))
    }

    @Test("a step up from one sensor to the other is no fast rise")
    func noFastRiseAcrossTheChange() {
        var alarm = Alarm(type: .fastRise)
        alarm.delta = 15
        alarm.monitoringWindow = 2
        #expect(!FastRiseCondition().evaluate(alarm: alarm, data: data([100, 120, 160], ofNewSensor: 1), now: .init()))
        #expect(FastRiseCondition().evaluate(alarm: alarm, data: data([100, 120, 160], ofNewSensor: nil), now: .init()))
        #expect(FastRiseCondition().evaluate(alarm: alarm, data: data([80, 100, 120, 160], ofNewSensor: 3), now: .init()))
    }
}
