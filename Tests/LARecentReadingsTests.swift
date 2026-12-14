// LoopFollow
// LARecentReadingsTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct LARecentReadingsTests {
    private typealias Reading = LARecentReadings.Reading

    @Test func sortsOldestFirst() {
        let result = LARecentReadings.combine(
            [Reading(date: 600, mgdl: 110)],
            [Reading(date: 300, mgdl: 100), Reading(date: 900, mgdl: 120)]
        )
        #expect(result.map(\.date) == [300, 600, 900])
    }

    @Test func sameReadingFromTwoSourcesIsKeptOnce() {
        let result = LARecentReadings.combine(
            [Reading(date: 1000, mgdl: 100)],
            [Reading(date: 1030, mgdl: 102)]
        )
        #expect(result == [Reading(date: 1030, mgdl: 102)])
    }

    @Test func readingsAMinuteApartAreBothKept() {
        let result = LARecentReadings.combine(
            [Reading(date: 1000, mgdl: 100)],
            [Reading(date: 1060, mgdl: 102)]
        )
        #expect(result.count == 2)
    }

    @Test func dropsReadingsOlderThanTheGraph() {
        let newest: TimeInterval = 20000
        let result = LARecentReadings.combine(
            [Reading(date: newest - LARecentReadings.keep - 1, mgdl: 90),
             Reading(date: newest - LARecentReadings.keep, mgdl: 95)],
            [Reading(date: newest, mgdl: 100)]
        )
        #expect(result.map(\.mgdl) == [95, 100])
    }

    @Test func ignoresMissingValues() {
        let result = LARecentReadings.combine([], [Reading(date: 100, mgdl: 0)])
        #expect(result.isEmpty)
    }
}
