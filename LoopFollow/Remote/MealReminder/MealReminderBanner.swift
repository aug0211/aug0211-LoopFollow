// LoopFollow
// MealReminderBanner.swift

import SwiftUI

/// The meal reminder on the Remote screen and on the card the bar above the tabs opens: its
/// countdown once Trio confirmed the command, with who set it when another device did, and
/// that it waits for Trio before. Each device controls only itself: the switch turns this
/// device's own alarm on or off, Hide takes the reminder off this device, and OK ends Time to
/// eat here. The other devices go on showing it.
struct MealReminderBanner: View {
    /// With this device's alarm switch, as on the card the bar above the tabs opens. Without it
    /// the banner is one row, as on the Remote screen, which has no room for more; a line under
    /// it says so where Hide would also take an alarm off.
    var showsAlarm = false

    @ObservedObject private var center = MealReminderCenter.shared
    @ObservedObject private var remoteType = Storage.shared.remoteType
    /// The alarm switch as just set, until that change is done.
    @State private var alarmChosen: (commandID: String, on: Bool)? = nil

    /// A device that sends no remote commands only follows: it shows the reminders and can ring
    /// for them, and has no Hide.
    private var canHide: Bool { remoteType.value != RemoteType.none }

    var body: some View {
        let meal = center.countdown
        let record = center.shown
        if meal != nil || center.waiting != nil {
            VStack(spacing: 8) {
                if let meal, let record {
                    shownCard(meal, record)
                }
                if let waiting = center.waiting {
                    waitingCard(waiting)
                }
            }
        }
    }

    // MARK: - Counting down, or Time to eat

    private func shownCard(_ meal: MealCountdown, _ record: MealReminderRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "fork.knife")
                    .font(.title2)
                    .foregroundColor(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    title(meal)
                    ForEach(details(meal, record), id: \.self) { line in
                        Text(line)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if center.countdownDue {
                    Button("OK") { center.answer(meal) }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                } else if canHide {
                    Button("Hide") { center.dismiss(record) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(ringsOnOwnWatch(record) ? "Hide on this iPhone and its watch" : "Hide on this device")
                }
            }
            if showsAlarm, !center.countdownDue {
                Divider()
                Toggle("Alarm on This Device", isOn: alarmBinding(record))
                    .tint(.orange)
                Text(alarmNote(record))
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if !center.countdownDue, canHide, let note = hideNote(record) {
                // The one row has no switch to say it: Hide here also takes the alarm off.
                Text(note)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
        .onChange(of: center.alarmChanges) { _, pending in
            if pending == 0 { alarmChosen = nil }
        }
        .onDisappear { alarmChosen = nil }
    }

    @ViewBuilder
    private func title(_ meal: MealCountdown) -> some View {
        if center.countdownDue {
            Text("Time to eat")
                .font(.headline)
        } else {
            HStack(spacing: 4) {
                Text("Time to eat in")
                Text(timerInterval: Date() ... max(Date(), meal.dueAt), countsDown: true)
                    .monospacedDigit()
            }
            .font(.headline)
        }
    }

    /// The amounts, who set it when another device did, and where it rings when the watch does.
    private func details(_ meal: MealCountdown, _ record: MealReminderRecord) -> [String] {
        var lines: [String] = []
        if !meal.summary.isEmpty { lines.append(meal.summary) }
        if let setBy = record.setBy {
            lines.append(setBy.isEmpty ? "Set on another device." : "Set by \(setBy).")
        } else if record.ringsOnWatch {
            lines.append("Rings on the watch.")
        }
        return lines
    }

    /// One this iPhone's own watch sent and rings: the two are one person's, so Hide here takes
    /// it off the watch too.
    private func ringsOnOwnWatch(_ record: MealReminderRecord) -> Bool {
        record.ringsOnWatch && !record.isShared
    }

    /// Whether the switch is on: as just set, else as the reminder's record has it.
    private func alarmIsOn(_ record: MealReminderRecord) -> Bool {
        if let chosen = alarmChosen, chosen.commandID == record.commandID { return chosen.on }
        return record.ringsHere
    }

    private func alarmBinding(_ record: MealReminderRecord) -> Binding<Bool> {
        Binding(
            get: { alarmIsOn(record) },
            set: { isOn in
                alarmChosen = (record.commandID, isOn)
                center.setAlarm(isOn, for: record)
            }
        )
    }

    /// What the switch does here, and what Hide does: it takes the reminder off this device,
    /// with its alarm, and off no other.
    private func alarmNote(_ record: MealReminderRecord) -> String {
        var note = "This device only shows the countdown."
        if alarmIsOn(record) {
            #if targetEnvironment(macCatalyst)
                note = "It comes as a notification with sound."
            #else
                note = MealReminderAlarmPermission.current.note
            #endif
        }
        guard canHide else { return note }
        let others = HubClient.shared.isConnected ? " The other devices keep it." : ""
        if ringsOnOwnWatch(record) {
            return note + " Hide takes it off this iPhone and tells its watch not to ring." + others
        }
        return note + " Hide takes it off this device" + (alarmIsOn(record) ? ", with its alarm here." : ".") + others
    }

    /// Under the one row without the switch: what Hide does to an alarm, where there is one.
    private func hideNote(_ record: MealReminderRecord) -> String? {
        if ringsOnOwnWatch(record) { return "Hide also tells the watch not to ring." }
        return record.ringsHere ? "Hide also turns off its alarm here." : nil
    }

    // MARK: - Waiting for Trio

    private func waitingCard(_ waiting: MealReminderRecord) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "hourglass")
                .font(.title2)
                .foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Meal reminder: \(waiting.minutes) min")
                    .font(.headline)
                Text("Starts when Trio confirms the \(waiting.commandType).")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if waiting.ringsOnWatch {
                    Text("Rings on the watch.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button("Cancel", role: .destructive) { center.dismiss(waiting) }
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }
}
