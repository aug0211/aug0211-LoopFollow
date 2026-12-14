// LoopFollow
// LARecentReadings+App.swift

// Fork-only: saves fetched readings for the Slim Live Activity graphs.

import Foundation

extension LARecentReadings {
    /// Saves the readings from the last few hours before `newest`.
    static func record(_ entries: [ShareGlucoseData], newest: TimeInterval) {
        let start = newest - keep
        merge(entries.filter { $0.date >= start && $0.sgv > 0 }
            .map { Reading(date: $0.date, mgdl: Double($0.sgv)) })
    }
}
