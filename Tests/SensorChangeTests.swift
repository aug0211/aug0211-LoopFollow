// LoopFollow
// SensorChangeTests.swift

import Foundation
@testable import LoopFollow
import Testing

/// After Trio changed the Dexcom G6 sensor it loops from: the step from one sensor to the other is no
/// change in glucose, so no delta is taken across it, and the sensor's age is that of the sensor in use.
struct SensorChangeTests {
    private let change = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ minutes: Double) -> Date {
        change.addingTimeInterval(minutes * 60)
    }

    // MARK: The step between two readings

    @Test("only the step from the old sensor's last reading to the new one's first is across the change")
    func stepAcrossTheChange() {
        // Trio dates the change one second after the old sensor's last reading.
        #expect(SensorChange.isBetween(at(-1.0 / 60), at(5), changedAt: change))
        #expect(SensorChange.isBetween(at(-5), at(0), changedAt: change))
        // Both readings of the old sensor, or both of the new one.
        #expect(!SensorChange.isBetween(at(-10), at(-5), changedAt: change))
        #expect(!SensorChange.isBetween(at(0), at(5), changedAt: change))
        #expect(!SensorChange.isBetween(at(5), at(10), changedAt: change))
        // Trio never changed sensors, or reads another CGM.
        #expect(!SensorChange.isBetween(at(-5), at(5), changedAt: nil))
        // In seconds since 1970, as the readings on the phone have their times.
        #expect(SensorChange.isBetween(1_799_999_999, 1_800_000_299, changedAt: 1_800_000_000))
        #expect(!SensorChange.isBetween(1_800_000_000, 1_800_000_300, changedAt: 1_800_000_000))
        #expect(!SensorChange.isBetween(1_799_999_699, 1_799_999_999, changedAt: 1_800_000_000))
        #expect(!SensorChange.isBetween(1_799_999_999, 1_800_000_299, changedAt: nil))
    }

    @Test("once the newest reading is the new sensor's, only that sensor's readings make a trend")
    func readingsOfTheSensorInUse() {
        let times = [at(10), at(5), at(-1), at(-6), at(-11)]
        #expect(SensorChange.currentSensorReadings(times, changedAt: change) { $0 } == [at(10), at(5)])
        // Until the new sensor has given a reading, the old one's still are the readings.
        let old = [at(-1), at(-6), at(-11)]
        #expect(SensorChange.currentSensorReadings(old, changedAt: change) { $0 } == old)
        // No change known: all of them, in any order.
        #expect(SensorChange.currentSensorReadings(times, changedAt: nil) { $0 } == times)
        #expect(SensorChange.currentSensorReadings([Date](), changedAt: change) { $0 }.isEmpty)
        #expect(SensorChange.currentSensorReadings([at(-6), at(5), at(-1)], changedAt: change) { $0 } == [at(5)])
    }

    @Test("the change is read from openaps.cgmSensors.activeSince")
    func readsTheChangeFromADevicestatus() throws {
        let openaps = try #require(try JSONSerialization.jsonObject(with: Data("""
        {"iob":{"iob":1.2},"cgmSensors":{"active":"8L4CWX","activeSince":"2027-01-15T08:00:00.000Z","secondary":"8LW6JL","secondaryReady":true}}
        """.utf8)) as? [String: Any])
        #expect(SensorChange.date(openaps: openaps) == change)
        #expect(SensorChange.date(openaps: ["cgmSensors": ["active": "8L4CWX"]]) == nil)
        #expect(SensorChange.date(openaps: ["iob": ["iob": 1.2]]) == nil)
        #expect(SensorChange.date(openaps: ["cgmSensors": ["active": "8L4CWX", "activeSince": "soon"]]) == nil)
        #expect(SensorChange.date(openaps: nil) == nil)
    }

    @Test("a date is written as Nightscout writes a treatment's created_at, and read back")
    func writesDatesAsNightscoutDoes() {
        #expect(SensorChange.isoText(change) == "2027-01-15T08:00:00Z")
        #expect(SensorChange.isoDate("2027-01-15T08:00:00Z") == change)
        #expect(SensorChange.isoDate("2027-01-15T08:00:00.000Z") == change)
        #expect(SensorChange.isoDate(42) == nil)
        #expect(SensorChange.isoDate(nil) == nil)
    }

    // MARK: The sensor's age

    @Test("the devicestatus says when the session of the sensor in use started")
    func readsTheSessionStart() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: Data("""
        {"active":"8LW6JL","activeSince":"2027-01-15T08:00:00Z","activeSessionStart":"2027-01-06T08:00:00.000Z","secondary":"8L4CWX","secondaryReady":true}
        """.utf8)) as? [String: Any])
        let sensors = try #require(TrioSensors(json: object))
        #expect(sensors.activeSince == change)
        #expect(sensors.activeSessionStart == change.addingTimeInterval(-9 * 86400))

        // One sensor, and none said: absent with no session.
        let alone = try #require(TrioSensors(json: ["active": "8LW6JL", "activeSessionStart": "2027-01-06T08:00:00Z"]))
        #expect(alone.activeSessionStart == change.addingTimeInterval(-9 * 86400))
        #expect(alone.secondary == nil)
        #expect(try #require(TrioSensors(json: ["active": "8LW6JL"])).activeSessionStart == nil)
    }

    // MARK: The bolus calculator's trend

    /// Readings every five minutes, newest first, as (minutes from the change, mg/dL). Each carries its
    /// delta from the reading before it, as the calculator's readings do.
    private func calculator(_ readings: [(minutes: Double, mgdl: Int)], changedAt: Date?) -> PhoneMealCalculationState {
        let state = PhoneMealCalculationState()
        state.bgHistory = readings.enumerated().map { index, reading in
            let before = index + 1 < readings.count ? readings[index + 1].mgdl : nil
            return .init(bgValue: reading.mgdl, timestamp: at(reading.minutes), delta: before.map { reading.mgdl - $0 })
        }
        state.currentBG = state.bgHistory.first
        state.loopStatus = .init(iob: 0, cob: 0, recommendedBolus: nil, isf: 50, carbRatio: 10, currentTarget: 100)
        state.sensorChangedAt = changedAt
        return state
    }

    @Test("without a change of sensor the trend is the 15-minute change, as before")
    func trendWithoutAChange() throws {
        let state = calculator([(15, 160), (10, 150), (5, 140), (0, 130)], changedAt: nil)
        state.updateRecommendedBolus()
        #expect(try #require(state.bolusCalc).delta == 30)
    }

    @Test("the first reading of another sensor has no trend, however far it is from the old sensor's")
    func noTrendForTheFirstReadingOfAnotherSensor() throws {
        // The old sensor read 110, 112, 111; the new one reads 150.
        let readings: [(minutes: Double, mgdl: Int)] = [(5, 150), (-0.02, 111), (-5.02, 112), (-10.02, 110)]
        let across = calculator(readings, changedAt: change)
        across.updateRecommendedBolus()
        let calc = try #require(across.bolusCalc)
        #expect(calc.delta == 0)
        #expect(calc.deltaEffect == 0)

        // The same readings from one sensor are a rise of 40 in 15 minutes.
        let same = calculator(readings, changedAt: nil)
        same.updateRecommendedBolus()
        #expect(try #require(same.bolusCalc).delta == 40)
        #expect(across.recommendedBolus < same.recommendedBolus)
    }

    @Test("from its second reading on, the trend comes from the new sensor's readings alone")
    func trendFromTheNewSensorAlone() throws {
        let second = calculator([(10, 154), (5, 150), (-0.02, 111), (-5.02, 112)], changedAt: change)
        second.updateRecommendedBolus()
        #expect(try #require(second.bolusCalc).delta == 4)

        let third = calculator([(15, 159), (10, 154), (5, 150), (-0.02, 111)], changedAt: change)
        third.updateRecommendedBolus()
        #expect(try #require(third.bolusCalc).delta == 9)

        // A change long before these readings changes nothing.
        let later = calculator([(75, 160), (70, 150), (65, 140), (60, 130)], changedAt: change)
        later.updateRecommendedBolus()
        #expect(try #require(later.bolusCalc).delta == 30)
    }

    @Test("a change that the newest reading is not yet past leaves the old sensor's trend")
    func trendBeforeTheNewSensorReads() throws {
        let state = calculator([(-0.02, 111), (-5.02, 112), (-10.02, 110), (-15.02, 100)], changedAt: change)
        state.updateRecommendedBolus()
        #expect(try #require(state.bolusCalc).delta == 11)
    }

    @Test("the calculator reads the change from Trio's devicestatus, and forgets it for Loop")
    func calculatorReadsTheChange() {
        let state = PhoneMealCalculationState()
        let trio = Data("""
        [{"openaps":{"iob":{"iob":1.0},"suggested":{"COB":0,"ISF":50,"timestamp":"2027-01-15T08:06:00Z"},
          "cgmSensors":{"active":"8L4CWX","activeSince":"2027-01-15T08:00:00.000Z"}}}]
        """.utf8)
        #expect(state.parseDeviceStatus(data: trio))
        #expect(state.sensorChangedAt == change)

        let never = Data(#"[{"openaps":{"iob":{"iob":1.0},"suggested":{"COB":0,"ISF":50},"cgmSensors":{"active":"8L4CWX"}}}]"#.utf8)
        #expect(state.parseDeviceStatus(data: never))
        #expect(state.sensorChangedAt == nil)

        #expect(state.parseDeviceStatus(data: trio))
        let loop = Data(#"[{"loop":{"iob":{"iob":1.0},"cob":{"cob":0},"timestamp":"2027-01-15T08:06:00Z"}}]"#.utf8)
        #expect(state.parseDeviceStatus(data: loop))
        #expect(state.sensorChangedAt == nil)
    }

    // MARK: The Live Activity's and the widgets' reading

    @Test("a reading says when it has no delta, and says nothing otherwise")
    func snapshotCarriesNoDelta() throws {
        let plain = Data(#"{"glucose":150,"delta":39,"trend":"flat","updatedAt":1800000300,"unit":"mgdl"}"#.utf8)
        let usual = try JSONDecoder().decode(GlucoseSnapshot.self, from: plain)
        #expect(!usual.noDelta)
        #expect(usual.delta == 39)
        let sent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(usual)) as? [String: Any])
        #expect(sent["noDelta"] == nil)

        let flagged = Data(#"{"glucose":150,"delta":39,"trend":"flat","updatedAt":1800000300,"unit":"mgdl","noDelta":true}"#.utf8)
        let first = try JSONDecoder().decode(GlucoseSnapshot.self, from: flagged)
        #expect(first.noDelta)
        let resent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? [String: Any])
        #expect(resent["noDelta"] as? Bool == true)
        #expect(try JSONDecoder().decode(GlucoseSnapshot.self, from: JSONEncoder().encode(first)) == first)
        // A copy for the renewal overlay keeps it.
        #expect(first.withRenewalOverlay(true).noDelta)
        #expect(!usual.withRenewalOverlay(true).noDelta)
    }
}
