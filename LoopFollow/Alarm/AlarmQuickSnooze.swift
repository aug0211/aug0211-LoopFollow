// LoopFollow
// AlarmQuickSnooze.swift

// Fork-only: each alarm's alert offers its own two snoozes and Acknowledge from a long press,
// on the iPhone, the Mac and the watch: "Snooze (15 min)" for its Default Snooze and "Snooze
// (30 min)" for its Second Snooze, which starts at double the Default Snooze. Each alarm has its
// own notification category, named by its id, used by the app's own alerts and by LF Hub's
// pushes alike. AlarmManager, AlarmSnoozeSection and AppDelegate only call in here, so upstream
// changes there merge cleanly.

import Combine
import SwiftUI
import UserNotifications

enum AlarmQuickSnooze {
    // MARK: - Lengths

    /// The Second Snooze, in the alarm's snooze units: as set, else double the Default Snooze,
    /// within the alarm's range. 0 is off.
    static func secondUnits(_ alarm: Alarm, set: Int? = nil) -> Int {
        guard alarm.type.snoozeTimeUnit != .none else { return 0 }
        let units = set ?? AlarmSnoozes.second(alarm.id) ?? alarm.snoozeDuration * 2
        return min(max(units, 0), alarm.type.snoozeRange.upperBound)
    }

    /// The snoozes an alarm's alert offers, in its snooze units: the Default Snooze, then the
    /// Second Snooze (`second`, else as set) when it is on and differs.
    static func snoozes(_ alarm: Alarm, second: Int? = nil) -> [Int] {
        guard alarm.type.snoozeTimeUnit != .none else { return [] }
        let first = alarm.snoozeDuration
        let other = second ?? secondUnits(alarm)
        var units: [Int] = []
        if first > 0 { units.append(first) }
        if other > 0, other != first { units.append(other) }
        return units
    }

    /// "15 min", "2 hr", "1 day": short enough for an alert's action.
    static func length(_ units: Int, _ unit: TimeUnit) -> String {
        switch unit {
        case .minute: units >= 60 && units % 60 == 0 ? "\(units / 60) hr" : "\(units) min"
        case .hour: "\(units) hr"
        case .day: units == 1 ? "1 day" : "\(units) days"
        case .none: ""
        }
    }

    static func title(_ units: Int, _ unit: TimeUnit) -> String {
        "Snooze (\(length(units, unit)))"
    }

    // MARK: - Categories

    /// Each alarm's category: its snoozes, then Acknowledge.
    static var categories: [UNNotificationCategory] {
        let alarms = Storage.shared.alarms.value
        // Before the first unlock the alarms are not read yet; the list waits for them.
        if StorageReadiness.ready.value {
            AlarmSnoozes.setAcknowledging(alarms.filter { $0.snoozeDuration == 0 }.map(\.id))
        }
        return alarms.map { alarm in
            let unit = alarm.type.snoozeTimeUnit
            let actions = snoozes(alarm).map {
                UNNotificationAction(identifier: AlarmSnoozeActions.identifier(units: $0), title: title($0, unit), options: [])
            } + [UNNotificationAction(identifier: "acknowledge", title: "Acknowledge", options: [])]
            return UNNotificationCategory(identifier: AlarmSnoozes.category(alarm.id), actions: actions,
                                          intentIdentifiers: [], options: [])
        }
    }

    /// The app's own alert of the current alarm takes that alarm's category.
    static func useAlarmCategory(_ content: UNMutableNotificationContent) {
        guard let alarmID = Observable.shared.currentAlarm.value,
              Storage.shared.alarms.value.contains(where: { $0.id == alarmID })
        else { return }
        content.categoryIdentifier = AlarmSnoozes.category(alarmID)
    }

    /// Each alarm's snoozes with their titles, for the watch's alerts.
    static var watchConfig: Data? {
        try? JSONEncoder().encode(entries(Storage.shared.alarms.value))
    }

    private static func entries(_ alarms: [Alarm]) -> [AlarmSnoozeActions.Entry] {
        alarms.map { alarm in
            AlarmSnoozeActions.Entry(id: alarm.id, snoozes: snoozes(alarm).map {
                AlarmSnoozeActions.Snooze(units: $0, title: title($0, alarm.type.snoozeTimeUnit))
            })
        }
    }

    // MARK: - Changes

    private static var observer: AnyCancellable?

    /// Registers the categories again and tells the watch whenever an alarm's snoozes change:
    /// an alarm added or removed, a Default Snooze or a Second Snooze changed. A snooze alone
    /// changes nothing here.
    static func observe() {
        guard observer == nil else { return }
        observer = Storage.shared.alarms.$value
            .map { entries($0) }
            .removeDuplicates()
            .dropFirst()
            .map { _ in () }
            .merge(with: secondChanged)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { changed() }
    }

    private static let secondChanged = PassthroughSubject<Void, Never>()

    private static func changed() {
        AlarmManager.registerNotificationCategories()
        PhoneSessionManager.shared.sendConfig()
    }

    static func setSecond(_ units: Int, for alarmID: UUID) {
        AlarmSnoozes.setSecond(units, for: alarmID)
        secondChanged.send()
    }

    // MARK: - Actions

    /// Snooze (15 min) or Snooze (30 min) on an alarm's alert: that alarm is snoozed for that long,
    /// here and, in Hub mode, at the hub. Does nothing for any other action.
    @MainActor static func snooze(_ response: UNNotificationResponse) {
        guard let units = AlarmSnoozeActions.units(response.actionIdentifier) else { return }
        let content = response.notification.request.content
        if let hubAlarm = (content.userInfo["lfhubAlarmId"] as? String).flatMap(UUID.init(uuidString:)) {
            HubClient.shared.adoptHubAlarm(hubAlarm)
        } else if let alarmID = AlarmSnoozes.alarmID(category: content.categoryIdentifier),
                  Storage.shared.alarms.value.contains(where: { $0.id == alarmID })
        {
            Observable.shared.currentAlarm.value = alarmID
        }
        AlarmManager.shared.performSnooze(units)
    }
}

/// The Second Snooze, under Default Snooze in each alarm's Snooze section.
struct SecondSnoozeRow: View {
    let alarm: Alarm

    /// The Second Snooze as set here; nil while it follows the Default Snooze.
    @State private var chosen: Int?

    init(alarm: Alarm) {
        self.alarm = alarm
        _chosen = State(initialValue: AlarmSnoozes.second(alarm.id))
    }

    private var units: Int {
        AlarmQuickSnooze.secondUnits(alarm, set: chosen)
    }

    var body: some View {
        if alarm.type.snoozeTimeUnit != .none {
            Stepper(
                value: Binding(
                    get: { units },
                    set: { newValue in
                        chosen = newValue
                        AlarmQuickSnooze.setSecond(newValue, for: alarm.id)
                    }
                ),
                in: 0 ... alarm.type.snoozeRange.upperBound,
                step: alarm.type.snoozeStep
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Second Snooze:")
                        Spacer()
                        Text(units == 0 ? "Off" : "\(units) \(alarm.type.snoozeTimeUnit.label)")
                            .foregroundColor(.secondary)
                    }
                    Text("Press and hold the alert for both snoozes.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }
}
