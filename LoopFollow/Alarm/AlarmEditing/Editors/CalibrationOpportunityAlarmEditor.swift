// LoopFollow
// CalibrationOpportunityAlarmEditor.swift

// Fork-only.

import SwiftUI

struct CalibrationOpportunityAlarmEditor: View {
    @Binding var alarm: Alarm

    var body: some View {
        Group {
            InfoBanner(
                text: "Alerts when it is a good time to take a finger stick and calibrate the CGM: glucose has been steady and should stay steady, with no recent carbs, strong insulin, exercise, new sensor or override in its first 2 hours in the way. Opening the alert opens the finger-stick sheet.",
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

            CalibrationIntervalSection(hours: $alarm.threshold)

            AlarmActiveSection(alarm: $alarm)
            AlarmAudioSection(alarm: $alarm, hideRepeat: true)
            AlarmSnoozeSection(alarm: $alarm)
        }
    }
}

/// "At Most Every": 15-minute steps up to 2 hours, then whole hours up to 48, kept in hours (the
/// alarm's `threshold`, which LF Hub reads the same way). The G7 takes about 10 minutes, two
/// readings, to finish with a calibration, so 15 minutes is the shortest wait offered.
private struct CalibrationIntervalSection: View {
    @Binding var hours: Double?

    static let choices: [Double] = stride(from: 0.25, through: 2, by: 0.25).map { $0 } + (3 ... 48).map(Double.init)

    /// The choice nearest the stored value.
    private var index: Int {
        let value = hours ?? CGMCalibrationOpportunity.defaultQuietHours
        return Self.choices.indices.min { abs(Self.choices[$0] - value) < abs(Self.choices[$1] - value) } ?? 0
    }

    var body: some View {
        Section(
            header: Text("How Often"),
            footer: Text("At most one alert in this time, and none this soon after a calibration. A finger stick taken only to check does not count.")
        ) {
            Stepper(
                onIncrement: index < Self.choices.count - 1 ? { hours = Self.choices[index + 1] } : nil,
                onDecrement: index > 0 ? { hours = Self.choices[index - 1] } : nil
            ) {
                HStack {
                    Text("At Most Every")
                    Spacer()
                    Text(Self.label(Self.choices[index]))
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    /// "15 min", "1 h 30 min", "12 h".
    static func label(_ hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
