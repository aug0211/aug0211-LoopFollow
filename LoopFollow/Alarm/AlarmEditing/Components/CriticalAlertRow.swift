// LoopFollow
// CriticalAlertRow.swift

// Fork-only: the Critical Alert switch in each alarm's Alert Sound section.
// AlarmAudioSection.swift only places it, so upstream changes there merge cleanly.

import SwiftUI
import UserNotifications

struct CriticalAlertRow: View {
    let alarmID: UUID

    @State private var isOn: Bool
    @State private var permission: UNNotificationSetting?

    init(alarmID: UUID) {
        self.alarmID = alarmID
        _isOn = State(initialValue: CriticalAlarms.isCritical(alarmID))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Critical Alert", isOn: Binding(
                get: { isOn },
                set: { newValue in
                    isOn = newValue
                    CriticalAlarms.setCritical(newValue, for: alarmID)
                    if newValue {
                        Task { await askPermission() }
                    }
                }
            ))
            if isOn, let note {
                Text(note)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .task { await readPermission() }
    }

    private var note: String? {
        switch permission {
        case .enabled:
            "Comes through Do Not Disturb, Focus and the silent switch. Plays the iOS critical alert sound instead of the alarm's tone, every \(Int(CriticalAlarmRinger.repeatInterval)) s plus the repeat delay while it repeats."
        case .disabled:
            "Critical alerts are off for LoopFollow. Turn on Critical Alerts in Settings > Notifications > LoopFollow."
        case .notSupported:
            "This build of LoopFollow can't send critical alerts."
        default:
            nil
        }
    }

    /// Asks once; iOS shows its critical alert prompt only the first time.
    private func askPermission() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge, .criticalAlert])
        await readPermission()
    }

    private func readPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        await MainActor.run { permission = settings.criticalAlertSetting }
    }
}
