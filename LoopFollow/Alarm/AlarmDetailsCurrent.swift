// LoopFollow
// AlarmDetailsCurrent.swift

// Fork-only: the app's own alarms take their details from the current state.

import Foundation

extension AlarmDetails {
    /// IOB, COB, basal and override as LoopFollow has them now.
    static func current() -> String? {
        GlucoseSnapshotBuilder.build(from: StorageCurrentGlucoseStateProvider()).flatMap { text($0) }
    }
}

extension LALatestReading {
    /// Saves LoopFollow's current reading, so LF Hub alarms show it even when the
    /// Live Activity has not drawn it.
    static func saveCurrent() {
        if let snapshot = GlucoseSnapshotBuilder.build(from: StorageCurrentGlucoseStateProvider()) {
            save(snapshot)
        }
    }
}
