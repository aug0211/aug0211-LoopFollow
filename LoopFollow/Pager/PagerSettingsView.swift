// LoopFollow
// PagerSettingsView.swift

import SwiftUI
import UIKit
import UserNotifications

/// Fork: Settings → Pager. How long a Pager button is held on the watch, and the watch's buttons:
/// whom each pages, what it says and its color. They stay on this phone and its watch; anyone can
/// change them, whatever their role on LF Hub.
struct PagerSettingsView: View {
    @ObservedObject private var stored = Storage.shared.pagerSettings
    @State private var people: [PagerPerson] = []
    @State private var loaded = false
    @State private var problem: String?
    @State private var critical: UNNotificationSetting?
    @State private var askedCritical = false

    var body: some View {
        Form {
            if !HubClient.shared.isHubMode {
                Section {
                    Text("Pager pages through LF Hub. Connect under Settings → LF Hub.")
                        .foregroundStyle(.secondary)
                }
            }

            Section(
                header: Text("Ring Through Silent Mode"),
                footer: Text("Pages to this phone, and to its watch, which follows the phone's notification settings, come as critical alerts: they sound through silent mode, Do Not Disturb and Focus.")
            ) {
                criticalRow
            }

            Section(
                header: Text("Hold to Send"),
                footer: Text("How long to hold a Pager button on the watch before the page goes out. Let go sooner and nothing is sent.")
            ) {
                Stepper(value: $stored.value.holdSeconds, in: PagerSettings.holdRange) {
                    HStack {
                        Text("Hold for")
                        Spacer()
                        Text("\(stored.value.hold) s").foregroundStyle(.secondary)
                    }
                }
            }

            Section(
                header: Text("Buttons"),
                footer: Text("Swipe up or down on the watch's Pager to switch. Pager starts on the first button, and on the person who paged you until you page them back.")
            ) {
                ForEach($stored.value.buttons) { $button in
                    HStack(spacing: 12) {
                        ColorPicker("Color", selection: color(of: $button), supportsOpacity: false)
                            .labelsHidden()
                        VStack(alignment: .leading, spacing: 2) {
                            TextField("Name on the button", text: $button.label)
                            Text(caption(for: button))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onMove { stored.value.buttons.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { stored.value.buttons.remove(atOffsets: $0) }

                addMenu
                if let addHint {
                    Text(addHint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let problem {
                Section { Text(problem).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Pager")
        .toolbar { EditButton() }
        .task {
            await readCritical()
            await loadPeople()
        }
        // Back from iPhone Settings, where critical alerts may have been turned on.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await readCritical() }
        }
        .onChange(of: stored.value) { _, _ in
            PhoneSessionManager.shared.sendConfig()
        }
    }

    /// The people and Everyone that have no button yet.
    private var addMenu: some View {
        let taken = Set(stored.value.buttons.map(\.target))
        let others = people.filter { !$0.me && !taken.contains($0.target) }
        let everyoneFree = !taken.contains(PagerButton.everyone)
        return Menu {
            ForEach(others) { person in
                Button(person.name) { add(target: person.target, label: person.name) }
            }
            if everyoneFree {
                Button("Everyone") { add(target: PagerButton.everyone, label: "All") }
            }
        } label: {
            Label("Add Button", systemImage: "plus.circle.fill")
        }
        .disabled(others.isEmpty && !everyoneFree)
    }

    @ViewBuilder
    private var criticalRow: some View {
        switch critical {
        case .enabled:
            Label("Critical alerts are on", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .notSupported:
            Text("This build of LoopFollow can't send critical alerts.")
                .foregroundStyle(.secondary)
        default:
            if askedCritical {
                Text("Critical alerts are off for LoopFollow. Turn on Critical Alerts in iPhone Settings → Notifications → LoopFollow.")
                    .foregroundStyle(.secondary)
                Button("Open iPhone Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } else {
                Button("Allow Critical Alerts") {
                    Task { await askCritical() }
                }
            }
        }
    }

    /// iOS shows its critical alert prompt the first time an app asks, and adds the Critical
    /// Alerts switch to Settings → Notifications from then on.
    private func askCritical() async {
        _ = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge, .criticalAlert])
        askedCritical = true
        await readCritical()
    }

    private func readCritical() async {
        let setting = await UNUserNotificationCenter.current().notificationSettings().criticalAlertSetting
        critical = setting
        HubCriticalAlerts.note(allowed: setting == .enabled) // LF Hub sends pages to this phone as critical alerts.
    }

    /// Why Add Button offers nothing, once the people are loaded.
    private var addHint: String? {
        guard loaded else { return nil }
        let taken = Set(stored.value.buttons.map(\.target))
        let others = people.filter { !$0.me }
        if others.isEmpty {
            return "No one else is on LF Hub yet. Invite family under Settings → LF Hub, and each person you can page shows up here."
        }
        if others.allSatisfy({ taken.contains($0.target) }), taken.contains(PagerButton.everyone) {
            return "Everyone on LF Hub has a button."
        }
        return nil
    }

    private func add(target: String, label: String) {
        let color: String
        if target == PagerButton.everyone {
            color = PagerColors.purple
        } else {
            let used = Set(stored.value.buttons.map(\.color))
            color = PagerColors.people.first { !used.contains($0) } ?? PagerColors.yellow
        }
        stored.value.buttons.append(PagerButton(target: target, label: label, color: color))
    }

    private func caption(for button: PagerButton) -> String {
        if button.pagesEveryone { return "Pages everyone" }
        guard let person = people.first(where: { $0.target == button.target }) else {
            return people.isEmpty ? "Pages one person" : "Pages someone no longer on LF Hub"
        }
        return person.hasWatch ? "Pages \(person.name) on their watch" : "Pages \(person.name)"
    }

    private func color(of button: Binding<PagerButton>) -> Binding<Color> {
        Binding(
            get: {
                let c = PagerColors.components(button.wrappedValue.color) ?? (red: 1, green: 0.84, blue: 0.04)
                return Color(red: c.red, green: c.green, blue: c.blue)
            },
            set: { newColor in
                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                guard UIColor(newColor).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
                button.wrappedValue.color = PagerColors.hex(red: Double(red), green: Double(green), blue: Double(blue))
            }
        )
    }

    private func loadPeople() async {
        guard HubClient.shared.isHubMode else { return }
        do {
            people = try PagerPerson.list(from: await HubClient.shared.pagerPeople())
            loaded = true
            problem = nil
        } catch {
            problem = "Couldn't load the people on LF Hub: \(error.localizedDescription)"
        }
    }
}

/// Fork: a person Pager can page, as LF Hub lists them (GET /v1/pager/people).
struct PagerPerson: Decodable, Identifiable {
    let id: String
    let name: String
    /// This phone's own person.
    let me: Bool
    let hasWatch: Bool

    var target: String { PagerID.normalized(id) }

    private struct List: Decodable { let people: [PagerPerson] }

    static func list(from data: Data) throws -> [PagerPerson] {
        try JSONDecoder().decode(List.self, from: data).people
    }
}
