// LoopFollow
// SlimSlotOptionTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct SlimSlotOptionTests {
    @Test func everyOptionSurvivesStorage() {
        for option in SlimSlotOption.allOptions {
            #expect(SlimSlotOption(rawValue: option.rawValue) == option)
        }
    }

    @Test func timeOptionsDoNotCollideWithMetrics() {
        let raws = SlimSlotOption.allOptions.map(\.rawValue)
        #expect(Set(raws).count == raws.count)
    }

    @Test func pickerStartsWithEmptyThenTimes() {
        let first = Array(SlimSlotOption.allOptions.prefix(4))
        #expect(first == [.empty, .timeSinceReading, .timeUntilNextReading, .readingTime])
        #expect(!SlimSlotOption.allOptions.dropFirst().contains(.empty))
    }

    @Test func unknownStoredValueIsRejected() {
        #expect(SlimSlotOption(rawValue: "not-a-slot") == nil)
    }

    @Test func defaultsMatchSweetDreams() {
        #expect(SlimSlotDefaults.lockScreen == [.metric(.delta), .timeSinceReading, .metric(.iob), .metric(.cob)])
        #expect(SlimSlotDefaults.dynamicIsland == [.metric(.delta), .metric(.cob), .metric(.iob)])
    }
}
