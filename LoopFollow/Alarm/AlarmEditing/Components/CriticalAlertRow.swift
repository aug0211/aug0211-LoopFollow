// LoopFollow
// CriticalAlertRow.swift

// Fork-only: the Critical Alert switch in each alarm's Alert Sound section, and the
// rows it hides. AlarmAudioSection.swift only places them, so upstream changes there
// merge cleanly.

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
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Critical Alert", isOn: Binding(
                get: { isOn },
                set: { newValue in
                    isOn = newValue
                    CriticalAlarmSettings.shared.setCritical(newValue, for: alarmID)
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
            "Comes through Do Not Disturb, Focus and the silent switch with the iOS critical alert sound, so the alarm has no tone of its own. Without LF Hub it alerts once. With LF Hub and Repeat on, it alerts again on each new reading that still meets it."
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
        let setting = settings.criticalAlertSetting
        await MainActor.run {
            permission = setting
            HubCriticalAlerts.note(allowed: setting == .enabled) // LF Hub sends critical alarms as critical alerts.
        }
    }
}

/// Which alarms are critical, observable so the alarm editor updates as the switch moves.
final class CriticalAlarmSettings: ObservableObject {
    static let shared = CriticalAlarmSettings()

    func isCritical(_ alarmID: UUID) -> Bool {
        CriticalAlarms.isCritical(alarmID)
    }

    func setCritical(_ critical: Bool, for alarmID: UUID) {
        objectWillChange.send()
        CriticalAlarms.setCritical(critical, for: alarmID)
    }
}

/// Hides a row that does nothing while the alarm sounds as a critical alert.
private struct HiddenWhenCritical: ViewModifier {
    let alarmID: UUID
    @ObservedObject var settings = CriticalAlarmSettings.shared

    @ViewBuilder
    func body(content: Content) -> some View {
        if !settings.isCritical(alarmID) {
            content
        }
    }
}

extension View {
    /// Hides this row while the alarm sounds as a critical alert: its tone and
    /// its delay between sounds have no effect then.
    func hiddenWhenCritical(_ alarmID: UUID) -> some View {
        modifier(HiddenWhenCritical(alarmID: alarmID))
    }
}
