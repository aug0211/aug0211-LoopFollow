// LoopFollow
// MacBGWidget.swift

// Fork-only: on a Mac there is no Live Activity, whose refresh keeps what the BG widget shows: the
// reading (GlucoseSnapshotStore) and the readings of its graph (LARecentReadings). The Mac app keeps
// them here instead, with each new reading, so its own BG widget (BGHomeWidget) shows the iPhone's
// card and a click opens LoopFollow on the Mac. BGData.swift only calls in here.

import Foundation

enum MacBGWidget {
    /// After each new reading. Does nothing on the iPhone, where the Live Activity keeps it.
    static func keepReading(_ entries: [ShareGlucoseData], newest: TimeInterval) {
        #if targetEnvironment(macCatalyst)
            LARecentReadings.record(entries, newest: newest)
            Task { await HubClient.shared.takeCardLook() } // the iPhone's card and meal reminder, with each reading
            if !LACardLook.hasPhoneRange { // the iPhone's range, once its card came (LACardLook)
                let lines = UnitSettingsStore.shared.effectiveThresholds()
                LAAppGroupSettings.setThresholds(lowMgdl: lines.low, highMgdl: lines.high)
            }
            MacAppGroupMirror.exportFromApp() // the widget's copy of the App Group settings, before it reloads
            guard let snapshot = GlucoseSnapshotBuilder.build(from: StorageCurrentGlucoseStateProvider()) else { return }
            GlucoseSnapshotStore.shared.save(snapshot)
        #endif
    }
}
