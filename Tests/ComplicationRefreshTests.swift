// LoopFollow
// ComplicationRefreshTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct ComplicationRefreshTests {
    private let reading = Date(timeIntervalSince1970: 1_800_000_000)

    private func reload(nowAfterReading seconds: TimeInterval, hub: Bool = false) -> TimeInterval {
        ComplicationRefresh.reloadDate(after: reading, now: reading.addingTimeInterval(seconds), hubPushes: hub)
            .timeIntervalSince(reading)
    }

    @Test("Reloads 20 seconds after the next reading is due")
    func reloadsAfterTheNextReading() {
        #expect(reload(nowAfterReading: 20) == 320)
        #expect(reload(nowAfterReading: 290) == 320)
    }

    @Test("With LF Hub pushing, reloads two minutes after the next reading is due, as the fallback")
    func hubPushesReloadLater() {
        #expect(reload(nowAfterReading: 20, hub: true) == 420)
    }

    @Test("A late or missing reading waits for the one after it")
    func lateReadingWaitsACadence() {
        #expect(reload(nowAfterReading: 330) == 620)
        #expect(reload(nowAfterReading: 430, hub: true) == 720)
    }

    @Test("After a long gap the reload stays on the readings' cadence, within one cadence")
    func longGapStaysOnCadence() {
        let delay = reload(nowAfterReading: 3 * 3600) - 3 * 3600
        #expect(delay > 0 && delay <= 320)
    }

    @Test("A reading from the future, or none, reloads within one cadence")
    func futureOrNoReading() {
        #expect(reload(nowAfterReading: -600) == -600 + 320)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ComplicationRefresh.reloadDate(after: nil, now: now, hubPushes: false) == now.addingTimeInterval(300))
    }

    @Test("The complication's push token survives the trip to the iPhone")
    func widgetPushRoundTrip() {
        let push = WatchWidgetPush(token: "abcd", active: true, appBundleId: "org.example.app.watchkitapp",
                                   widgetBundleId: "org.example.app.watchkitapp.widgets")
        #expect(WatchWidgetPush(dictionary: push.dictionary) == push)
        #expect(WatchWidgetPush(dictionary: ["active": true]) == nil)
    }
}
