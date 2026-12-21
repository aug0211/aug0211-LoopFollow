// LoopFollow
// CalibrationOpportunityAlarmEditor.swift

// Fork-only.

import SwiftUI

struct CalibrationOpportunityAlarmEditor: View {
    @Binding var alarm: Alarm

    var body: some View {
        Group {
            InfoBanner(
                text: "Alerts when it is a good time to take a finger stick and calibrate the CGM: glucose has been steady and should stay steady, with no recent carbs, strong insulin, exercise or new sensor in the way. Opening the alert opens the finger-stick sheet.",
                alarmType: alarm.type
            )

            AlarmGeneralSection(alarm: $alarm)

            AlarmStepperSection(
                header: "Steady For",
                footer: "How long glucose must have been steady before it alerts.",
                title: "At Least",
                range: 10 ... 60,
                step: 5,
                unitLabel: "min",
                value: $alarm.persistentMinutes
            )

            AlarmStepperSection(
                header: "How Often",
                footer: "At most one alert in this time, and none this soon after a calibration. A finger stick taken only to check does not count.",
                title: "At Most Every",
                range: 2 ... 48,
                step: 1,
                unitLabel: "h",
                value: $alarm.threshold
            )

            AlarmActiveSection(alarm: $alarm)
            AlarmAudioSection(alarm: $alarm, hideRepeat: true)
            AlarmSnoozeSection(alarm: $alarm)
        }
    }
}
