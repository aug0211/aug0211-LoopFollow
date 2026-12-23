// LoopFollow
// MealReminderViews.swift

import SwiftUI

/// Whether the meal reminder can ring as a system alarm.
enum MealReminderAlarmPermission {
    case allowed
    case notAsked
    case denied
    /// Before iOS 26: it comes as a notification.
    case unavailable

    static var current: MealReminderAlarmPermission {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
            if #available(iOS 26, *) {
                if HubAlarmKit.isAuthorized { return .allowed }
                return HubAlarmKit.canAsk ? .notAsked : .denied
            }
        #endif
        return .unavailable
    }

    /// Asks once; afterwards only the Settings app changes it.
    static func request() async -> MealReminderAlarmPermission {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
            if #available(iOS 26, *) {
                _ = await HubAlarmKit.requestAuthorization()
            }
        #endif
        return current
    }

    var note: String {
        switch self {
        case .allowed, .notAsked:
            return "It rings through silent mode and Focus."
        case .denied:
            return "Alarms are off for LoopFollow in the Settings app, so it comes as a notification that silent mode and Focus can mute."
        case .unavailable:
            return "Before iOS 26 it comes as a notification that silent mode and Focus can mute."
        }
    }

    /// Whether Trio can reply to this phone: without LoopFollow's APNs key no reply comes, and no reminder starts.
    static var trioCanReply: Bool {
        !Storage.shared.lfKeyId.value.isEmpty && !Storage.shared.lfApnsKey.value.isEmpty
            && !Observable.shared.loopFollowDeviceToken.value.isEmpty
    }

    static let noReplyNote = "LoopFollow's APNs key isn't set (App Settings, APN), so Trio can't confirm and the reminder won't start."
}

/// Remote settings for "Remind me to eat" (Trio): the switch and up to three quick times.
struct MealReminderSettingsSection: View {
    @ObservedObject private var enabled = Storage.shared.mealReminderEnabled
    @ObservedObject private var presets = Storage.shared.mealReminderPresets
    @State private var permission = MealReminderAlarmPermission.current

    var body: some View {
        Section(header: Text("Meal Reminder"), footer: Text(footer)) {
            Toggle("Remind Me to Eat", isOn: $enabled.value)
            if enabled.value {
                ForEach(presets.value.indices, id: \.self) { index in
                    Picker("Quick Time \(index + 1)", selection: presetBinding(index)) {
                        ForEach(MealReminder.minutesRange, id: \.self) { minutes in
                            Text("\(minutes) min").tag(minutes)
                        }
                    }
                    .pickerStyle(.menu)
                }
                .onDelete { offsets in
                    guard presets.value.count > offsets.count else { return }
                    presets.value.remove(atOffsets: offsets)
                }
                if presets.value.count < MealReminder.maxPresets {
                    Button("Add Quick Time") {
                        let next = min((presets.value.max() ?? 0) + 15, MealReminder.minutesRange.upperBound)
                        presets.value.append(next)
                    }
                }
            }
        }
        .onAppear { permission = .current }
        .onChange(of: enabled.value) { isOn in
            guard isOn else { return }
            Task { permission = await MealReminderAlarmPermission.request() }
        }
    }

    private var footer: String {
        var text = "Adds \"Remind Me to Eat\" to the Meal screen and to the watch's bolus confirmation. "
            + "The reminder starts when Trio confirms the meal or bolus. One sent from this iPhone rings here and shows on its "
            + "Apple Watch; one sent from the watch rings only on the watch, even when this iPhone isn't with it."
        text += " With LF Hub, every device on the hub shows the countdown, and each can turn on its own alarm for it."
        guard enabled.value else { return text }
        text += " " + permission.note
        if !MealReminderAlarmPermission.trioCanReply { text += "\n\n" + MealReminderAlarmPermission.noReplyNote }
        text += "\n\nSwipe a quick time to delete it."
        return text
    }

    private func presetBinding(_ index: Int) -> Binding<Int> {
        Binding(
            get: { presets.value.indices.contains(index) ? presets.value[index] : MealReminder.minutesRange.lowerBound },
            set: { minutes in
                guard presets.value.indices.contains(index) else { return }
                presets.value[index] = minutes
            }
        )
    }
}

/// "Remind me to eat" on the Meal screen. Off each time the screen opens; turned on, it
/// starts at `suggestedMinutes` (the meal time set ahead, or the pre-bolus typed) or at
/// the first quick time. `minutes` is 0 while off.
struct MealReminderSection: View {
    @Binding var minutes: Int
    let suggestedMinutes: () -> Int?
    @ObservedObject private var presets = Storage.shared.mealReminderPresets
    @State private var permission = MealReminderAlarmPermission.current

    private var quickTimes: [Int] {
        let sanitized = MealReminder.sanitizedPresets(presets.value)
        return sanitized.isEmpty ? [MealReminder.defaultPresets[0]] : sanitized
    }

    var body: some View {
        Section(header: Text("Meal Reminder"), footer: Text(footer)) {
            Toggle("Remind Me to Eat", isOn: Binding(
                get: { minutes > 0 },
                set: { isOn in
                    if isOn {
                        minutes = suggestedMinutes() ?? quickTimes[0]
                        Task { permission = await MealReminderAlarmPermission.request() }
                    } else {
                        minutes = 0
                    }
                }
            ))
            if minutes > 0 {
                HStack(spacing: 8) {
                    ForEach(quickTimes, id: \.self) { value in
                        Button("\(value) min") { minutes = value }
                            .buttonStyle(.bordered)
                            .tint(minutes == value ? .orange : .gray)
                    }
                }
                Stepper("\(minutes) min after Trio confirms", value: $minutes, in: MealReminder.minutesRange)
            }
        }
    }

    private var footer: String {
        guard minutes > 0 else { return "Rings when it's time to eat, counting from Trio's confirmation." }
        var text = "Rings on this iPhone and its Apple Watch \(minutes) min after Trio confirms. " + permission.note
        if !MealReminderAlarmPermission.trioCanReply { text += "\n\n" + MealReminderAlarmPermission.noReplyNote }
        return text
    }
}
