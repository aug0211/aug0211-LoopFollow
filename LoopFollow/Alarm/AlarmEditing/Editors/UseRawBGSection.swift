// LoopFollow
// UseRawBGSection.swift

// Fork-only: the Low alarm's "Use Raw BG Too" switch (UrgentLowRule). LowBgAlarmEditor.swift only
// calls in here.

import SwiftUI

struct UseRawBGSection: View {
    @Binding var alarm: Alarm

    private var raisedText: String {
        UnitSettingsStore.shared.glucoseUnit == .mmolL
            ? String(format: "%.1f mmol/L", UrgentLowRule.raisedMmol)
            : String(format: "%.0f mg/dL", UrgentLowRule.raisedMgdl)
    }

    var body: some View {
        Section(
            header: Text("URGENT LOW"),
            footer: Text("While Trio smooths glucose, also alert when the raw CGM reading is at or below the limit, "
                + "as smoothing lags a fast fall. When the raw reading is unavailable, as from Dexcom Share, "
                + "the smoothed BG is checked against a limit \(raisedText) higher. Without smoothing this makes no difference. "
                + "It starts on for the Low alarm with the lowest limit.")
        ) {
            Toggle("Use Raw BG Too", isOn: Binding(
                get: { alarm.useRawBG == true },
                set: { alarm.useRawBG = $0 }
            ))
        }
    }
}
