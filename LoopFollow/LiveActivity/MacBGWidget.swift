// LoopFollow
// MacBGWidget.swift

// Fork-only: on a Mac there is no Live Activity, whose refresh keeps the reading the BG widget
// shows (GlucoseSnapshotStore). The Mac app keeps it here instead, with each new reading, so its own
// BG widget (BGHomeWidget) shows it and a click opens LoopFollow on the Mac. BGData.swift only calls in here.

import Foundation

enum MacBGWidget {
    /// After each new reading. Does nothing on the iPhone, where the Live Activity keeps it.
    static func keepReading() {
        #if targetEnvironment(macCatalyst)
            let lines = UnitSettingsStore.shared.effectiveThresholds()
            LAAppGroupSettings.setThresholds(lowMgdl: lines.low, highMgdl: lines.high)
            guard let snapshot = GlucoseSnapshotBuilder.build(from: StorageCurrentGlucoseStateProvider()) else { return }
            GlucoseSnapshotStore.shared.save(snapshot)
        #endif
    }
}
