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
                    NavigationLink {
                        PagerButtonEditor(button: $button, caption: caption(for: button))
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Self.color(button.color))
                                .frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(button.label.isEmpty ? "No name" : button.label)
                                Text(caption(for: button))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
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

    /// A Pager color, "#RRGGBB"; yellow for anything else.
    static func color(_ hex: String) -> Color {
        let c = PagerColors.components(hex) ?? (red: 1, green: 0.84, blue: 0.04)
        return Color(red: c.red, green: c.green, blue: c.blue)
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

/// Fork: one Pager button: its name on the watch and its color, from the colors Pager offers.
private struct PagerButtonEditor: View {
    @Binding var button: PagerButton
    let caption: String

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 5)

    var body: some View {
        Form {
            Section(header: Text("Name on the Watch"), footer: Text(caption)) {
                TextField("Name", text: $button.label)
            }

            Section(header: Text("Color")) {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(PagerColors.palette) { option in
                        swatch(option)
                    }
                }
                .padding(.vertical, 6)
            }

            Section(header: Text("On the Watch")) {
                HStack {
                    Spacer()
                    preview
                    Spacer()
                }
                .padding(.vertical, 8)
                .listRowBackground(Color.black)
            }
        }
        .navigationTitle(button.label.isEmpty ? "Button" : button.label)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func swatch(_ option: PagerColor) -> some View {
        let chosen = option.hex.caseInsensitiveCompare(button.color) == .orderedSame
        return Button {
            button.color = option.hex
        } label: {
            Circle()
                .fill(PagerSettingsView.color(option.hex))
                .frame(width: 40, height: 40)
                .overlay {
                    if chosen {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(PagerColors.isLight(option.hex) ? Color.black : Color.white)
                    }
                }
                .overlay(Circle().stroke(Color.primary, lineWidth: chosen ? 2.5 : 0).padding(-4))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// The button as the watch shows it: its color, with the name above it.
    private var preview: some View {
        let ink: Color = PagerColors.isLight(button.color) ? Color(red: 0.1, green: 0.08, blue: 0) : .white
        return VStack(alignment: .trailing, spacing: 8) {
            Text(button.label.isEmpty ? "Name" : button.label)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(PagerSettingsView.color(button.color))
            ZStack {
                Circle().fill(PagerSettingsView.color(button.color))
                Circle().fill(RadialGradient(colors: [.white.opacity(0.22), .clear], center: UnitPoint(x: 0.3, y: 0.25),
                                             startRadius: 0, endRadius: 80))
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(ink)
            }
            .frame(width: 110, height: 110)
        }
        .frame(width: 150)
    }
}
