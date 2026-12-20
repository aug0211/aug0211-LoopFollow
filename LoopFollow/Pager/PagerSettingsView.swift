// LoopFollow
// PagerSettingsView.swift

import AppIntents
import AVFoundation
import Combine
import SwiftUI
import UIKit
import UserNotifications

/// Fork: Settings → Pager. How long a Pager button is held on the watch, the watch's buttons: whom
/// each pages, what it says and its color, and the Quick Messages and Quick Replies. They stay on
/// this phone and its watch; anyone can change them, whatever their role on LF Hub. Pager on the
/// iPhone, above Remote's buttons, is further down this file.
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
                    Text("Pager works in LF Hub mode: join under Settings → LF Hub, then choose LoopFollow Hub under Settings → Background Refresh.")
                        .foregroundStyle(.secondary)
                }
            }

            if !HubClient.isMac { // A Mac has no critical alerts.
                Section(
                    header: Text("Ring Through Silent Mode"),
                    footer: Text(UIDevice.current.userInterfaceIdiom == .phone
                        ? "Pages to this iPhone, and to its watch, which follows the iPhone's notification settings, come as critical alerts: they sound through silent mode, Do Not Disturb and Focus."
                        : "Pages to this device come as critical alerts: they sound through silent mode, Do Not Disturb and Focus.")
                ) {
                    criticalRow
                }
            }

            Section(
                header: Text("Buttons"),
                footer: Text("Swipe up or down on Pager to switch. A quick brush of a button sends nothing. Hold it a moment and it chirps; let go and it pages, with the preset picked under it. Keep holding and speak, and it sends a voice message instead. Slide off the button to cancel. Pager starts on the first button, and on the person who paged you until you page them back.")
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

            Section(
                header: Text("Presets"),
                footer: Text("Pick a preset under Pager's button, then push, and the page carries it. Each is good for its time: after it, the page expires everywhere it went, its alert too, so nobody acts on an old one. Until someone takes it suits an ask, as I need help. Quick Replies answer a page right from its alert, after ✅ Done.")
            ) {
                ForEach($stored.value.presets) { $preset in
                    Picker(selection: $preset.minutes) {
                        ForEach(PagerPreset.choices, id: \.self) { minutes in
                            Text(PagerPreset.label(minutes)).tag(minutes)
                        }
                    } label: {
                        Text(preset.text)
                            .lineLimit(2)
                    }
                }
                NavigationLink {
                    PagerTextsEditor(kind: .messages, texts: $stored.value.messages, name: myName)
                } label: {
                    LabeledContent("Edit Presets", value: "\(stored.value.presets.count)")
                }
                NavigationLink {
                    PagerTextsEditor(kind: .replies, texts: $stored.value.replies, name: myName)
                } label: {
                    LabeledContent("Quick Replies", value: "\(stored.value.replies.count)")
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
        .onChange(of: stored.value) { old, new in
            PhoneSessionManager.shared.sendConfig()
            // New Quick Replies go on page alerts at once.
            if old.replies != new.replies { PagerReplies.register(PagerReplies.categories(new.replies)) }
        }
    }

    /// The name a page from this phone shows, as LF Hub names it: "Dad", from "Dad’s iPhone 17 Pro".
    private var myName: String {
        people.first(where: \.me).map { PagerText.shortName($0.name) } ?? "Me"
    }

    /// The people and Everyone that have no button yet.
    private var addMenu: some View {
        let taken = Set(stored.value.buttons.map(\.target))
        let others = people.filter { !$0.me && !taken.contains($0.target) }
        let everyoneFree = !taken.contains(PagerButton.everyone)
        return Menu {
            ForEach(others) { person in
                Button(person.name) { add(target: person.target, label: PagerText.shortName(person.name)) }
            }
            if everyoneFree {
                Button("Everyone") { add(target: PagerButton.everyone, label: "Everyone") }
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
            PagerNames.follow(people)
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

/// Fork: LF Hub's users on this device: their names on Pager's buttons, and their photos as the
/// pictures LoopFollow shows for them, by their names on LF Hub and the names they send remote
/// commands under: beside their meals and boluses on the graph, and in Pager.
@MainActor
enum HubPeople {
    /// How often the hub sync reads the users again.
    private static let every: TimeInterval = 15 * 60
    private static var readAt: Date?

    /// Posted when LF Hub says a user or device changed, a name or a photo, so the lists that show
    /// them read them again.
    static let changed = Notification.Name("HubPeopleChanged")

    /// Reads the users from LF Hub, at most every 15 minutes unless `now`, as when LF Hub says they
    /// changed; quiet when it can't.
    static func refresh(now: Bool = false) async {
        guard HubClient.shared.isConnected else { return }
        if !now, let readAt, Date().timeIntervalSince(readAt) < every { return }
        readAt = Date()
        if now { NotificationCenter.default.post(name: changed, object: nil) }
        guard let list = try? await HubClient.shared.users() else { return }
        await apply(list)
    }

    /// Takes the users' names for Pager's buttons, and their photos, fetching only those that changed.
    static func apply(_ list: HubClient.Users) async {
        PagerNames.follow(Dictionary(list.users.map { ($0.id.uuidString, $0.name) }, uniquingKeysWith: { first, _ in first }))
        // A name another user with a photo goes by keeps that photo: a user without one, as a Mac
        // that is a test user sending commands under its owner's name, never clears it.
        let shown = Set(list.users.filter { $0.photo != nil }.flatMap { Self.names(of: $0, in: list) }
            .map(SenderAvatarStore.key))
        for user in list.users {
            let userNames = Self.names(of: user, in: list)
            guard let version = user.photo else {
                SenderAvatarStore.shared.removeHubPhoto(for: userNames.filter { !shown.contains(SenderAvatarStore.key($0)) })
                continue
            }
            if SenderAvatarStore.shared.hasHubPhoto(version: version, for: userNames) { continue }
            if let data = try? await HubClient.shared.userPhoto(user.id) {
                SenderAvatarStore.shared.setHubPhoto(data, version: version, for: userNames)
            }
        }
    }

    /// The names a user's photo shows for: theirs on LF Hub, and the name they send remote commands
    /// under, unless that is another user's name on LF Hub, which is theirs.
    static func names(of user: HubClient.User, in list: HubClient.Users) -> [String] {
        let others = Set(list.users.filter { $0.id != user.id }.map { SenderAvatarStore.key($0.name) })
        guard let sender = user.senderName, !others.contains(SenderAvatarStore.key(sender)),
              SenderAvatarStore.key(sender) != SenderAvatarStore.key(user.name)
        else { return [user.name] }
        return [user.name, sender]
    }
}

/// Fork: each person's Pager button follows their user's name on LF Hub (Settings → LF Hub → Users),
/// here and on the watch, so a name shows the same everywhere. The names come with the users
/// (HubPeople), which the open app reads again as soon as one changes.
@MainActor
enum PagerNames {
    static func follow(_ people: [PagerPerson]) {
        follow(Dictionary(people.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Takes the names, by hub id; sends the watch its settings again when one changed.
    static func follow(_ names: [String: String]) {
        var settings = Storage.shared.pagerSettings.value
        guard settings.followNames(names) else { return }
        Storage.shared.pagerSettings.value = settings
        PhoneSessionManager.shared.sendConfig()
    }
}

/// Fork: one Pager button: its name on the watch and its color, from the colors Pager offers.
private struct PagerButtonEditor: View {
    @Binding var button: PagerButton
    let caption: String

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 5)

    var body: some View {
        Form {
            if button.pagesEveryone {
                Section(header: Text("Name on the Watch"), footer: Text(caption)) {
                    TextField("Name", text: $button.label)
                }
            } else {
                Section(
                    header: Text("Name"),
                    footer: Text("\(caption). A person's button shows their user name, which they or an admin change under Settings → LF Hub → Users.")
                ) {
                    Text(button.label.isEmpty ? "No name" : button.label)
                }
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
        let chosen = PagerColors.canonical(option.hex) == PagerColors.canonical(button.color)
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
        VStack(alignment: .trailing, spacing: 8) {
            Text(button.label.isEmpty ? "Name" : button.label)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color(pagerHex: PagerColors.shades(button.color).name))
            PagerFace(hex: button.color, diameter: 110) { _ in
                PagerWalkieTalkie(d: 110)
            }
        }
        .frame(width: 150)
    }
}

// MARK: - Quick Messages and Quick Replies

/// Fork: Settings → Pager → Quick Messages or Quick Replies, in the order they show: touch and hold
/// a row to drag it, swipe it to delete, tap it to edit. Each row shows in full what fits on a page
/// alert's title line after this phone's name, and dimmed what shows only in the message under it.
private struct PagerTextsEditor: View {
    enum Kind {
        case messages, replies
    }

    let kind: Kind
    @Binding var texts: [String]
    /// The name a page from this phone shows: "Dad".
    let name: String

    @State private var editing: Editing?

    private struct Editing: Identifiable {
        let id = UUID()
        /// The text's place in the list; nil for a new one.
        let index: Int?
        let text: String
    }

    /// The longest list.
    static let most = 20

    var body: some View {
        List {
            Section {
                ForEach(Array(texts.enumerated()), id: \.element) { index, text in
                    Button {
                        editing = Editing(index: index, text: text)
                    } label: {
                        row(index: index, text: text)
                    }
                    .foregroundStyle(.primary)
                }
                .onMove { texts.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { texts.remove(atOffsets: $0) }

                if texts.count < Self.most {
                    Button {
                        editing = Editing(index: nil, text: "")
                    } label: {
                        Label(kind == .messages ? "Add Preset" : "Add Reply", systemImage: "plus.circle.fill")
                    }
                }
            } footer: {
                footer
            }
        }
        .navigationTitle(kind == .messages ? "Presets" : "Quick Replies")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .sheet(item: $editing) { item in
            PagerTextSheet(kind: kind, name: name, original: item.text, isNew: item.index == nil,
                           taken: Set(texts).subtracting([item.text])) { text in
                save(text, at: item.index)
            }
        }
    }

    private func row(index: Int, text: String) -> some View {
        let split = PagerText.titleSplit(name: name, text: text)
        return HStack(spacing: 10) {
            if kind == .replies {
                Image(systemName: "bell.fill")
                    .font(.footnote)
                    .foregroundStyle(index < PagerText.alertReplies ? Color.accentColor : Color.clear)
                    .frame(width: 16)
            }
            (Text(split.shown) + Text(split.rest.isEmpty || split.shown.isEmpty ? split.rest : " " + split.rest)
                .foregroundStyle(.secondary))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var footer: some View {
        switch kind {
        case .messages:
            Text("Touch and hold to drag into order; the watch lists them the same way. A new one gets 5 minutes, 30 for a meal, or until someone takes it for help; change it under Settings → Pager. Dimmed words don't fit on the alert's first line after “\(name):” and show in the message below it.")
        case .replies:
            Text("The first \(PagerText.alertReplies), marked \(Image(systemName: "bell.fill")), shows on a page's alert, after ✅ Done and before Reply… to say or type anything else. Touch and hold to drag into order. Dimmed words don't fit on the alert's first line and show in the message below it.")
        }
    }

    /// Saves the sheet's text: in its place, or at the end for a new one; nil deletes it.
    private func save(_ text: String?, at index: Int?) {
        if let index, texts.indices.contains(index) {
            if let text { texts[index] = text } else { texts.remove(at: index) }
        } else if let text {
            texts.append(text)
        }
    }
}

/// Fork: one Quick Message or Quick Reply, as it is typed, with the page alert it makes.
private struct PagerTextSheet: View {
    let kind: PagerTextsEditor.Kind
    let name: String
    let original: String
    let isNew: Bool
    /// The others in the list; the same one twice is not saved.
    let taken: Set<String>
    /// The text to save; nil deletes it.
    let done: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @FocusState private var focused: Bool

    init(kind: PagerTextsEditor.Kind, name: String, original: String, isNew: Bool, taken: Set<String>,
         done: @escaping (String?) -> Void)
    {
        self.kind = kind
        self.name = name
        self.original = original
        self.isNew = isNew
        self.taken = taken
        self.done = done
        _draft = State(initialValue: original)
    }

    private var cleaned: String { PagerText.clean(draft) }
    private var duplicate: Bool { taken.contains(cleaned) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(kind == .messages ? "Message" : "Reply", text: $draft, axis: .vertical)
                        .lineLimit(1 ... 4)
                        .focused($focused)
                } footer: {
                    HStack {
                        if duplicate { Text("Already in the list") }
                        Spacer()
                        Text("\(cleaned.count)/\(PagerText.maxLength)").monospacedDigit()
                    }
                }

                Section("On the Alert") {
                    PagerAlertPreview(name: name, text: cleaned.isEmpty ? nil : cleaned)
                        .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
                        .listRowBackground(Color.black)
                }

                if !isNew {
                    Section {
                        Button("Delete", role: .destructive) {
                            done(nil)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Done") {
                        done(cleaned)
                        dismiss()
                    }
                    .disabled(cleaned.isEmpty || duplicate)
                }
            }
            .onChange(of: draft) { _, new in
                if new.count > PagerText.maxLength { draft = String(new.prefix(PagerText.maxLength)) }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.large]) // Opens as it looks with the keyboard up: no jump from half-height glass.
    }

    private var title: String {
        switch (kind, isNew) {
        case (.messages, true): "New Preset"
        case (.messages, false): "Preset"
        case (.replies, true): "New Reply"
        case (.replies, false): "Reply"
        }
    }
}

/// Fork: a page's alert as the watch shows it in Notification Center: the title on one line, and
/// the whole message under it when it is too long for the title.
private struct PagerAlertPreview: View {
    let name: String
    let text: String?

    var body: some View {
        let alert = PagerText.alert(name: name, text: text, all: false, voiceSeconds: nil)
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(Color(pagerHex: PagerColors.yellow))
                .frame(width: 30, height: 30)
                .overlay { PagerWalkieTalkie(d: 30).foregroundStyle(.black) }
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("LOOPFOLLOW")
                        .font(.caption2.weight(.semibold))
                    Spacer()
                    Text("now")
                        .font(.caption2)
                }
                .foregroundStyle(.white.opacity(0.55))
                Text(alert.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let message = alert.body {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(white: 0.16)))
    }
}

// MARK: - Pager on the iPhone

/// Fork: Pager on the iPhone: pages through LF Hub, and answers a page's alert with a Quick Reply.
@MainActor
final class PhonePager {
    static let shared = PhonePager()

    enum Outcome: Equatable {
        case sent
        case failed(String)
    }

    /// Pages a person, by their hub id, or everyone, with a short message or a voice message when
    /// there is one. With `about`, the page it answers, it is a reply. The conversation is read again.
    func page(to target: String, text: String? = nil, voice: (clip: Data, ms: Int)? = nil,
              about: String? = nil, minutes: Int? = nil) async -> Outcome
    {
        let message = text.map(PagerText.clean).flatMap { $0.isEmpty ? nil : $0 }
        do {
            // The open app reads the conversation again as LF Hub's bundle tells of the page.
            // How long the presses since the last page lasted, for LF Hub's log (PagerPressLog).
            let outcome = try await HubClient.shared.pagerPage(to: target, text: message, voice: voice, about: about,
                                                               presses: PagerPressLog.take(), minutes: minutes)
            guard outcome.reached > 0 else { return .failed(outcome.people == 0 ? "No one to page" : "No one reached") }
            return .sent
        } catch let error as HubClient.HubError {
            switch error {
            case .notConnected: return .failed("Not on LF Hub")
            case let .http(code, _) where code == 429: return .failed("Too many pages. Wait a minute")
            case let .http(code, _) where code == 404: return .failed("Not on LF Hub anymore")
            default: return .failed("No connection to LF Hub")
            }
        } catch {
            return .failed("No connection to LF Hub")
        }
    }

    /// A Quick Reply, or one typed with Reply…, on a page's alert: pages the sender back with it, as a
    /// reply to the page. When it cannot go, an alert says so, since the app may not be open to show it.
    func reply(to page: PagePayload, text: String) async {
        guard case let .failed(why) = await self.page(to: page.from, text: text, about: page.pageID) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Reply not sent"
        content.body = "\(Storage.shared.pagerSettings.value.label(for: page.from) ?? page.fromName): \(text). \(why)."
        content.sound = .default
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: "lfpage-reply-\(page.id)", content: content, trigger: nil))
    }

    /// ✅ Done on a page's alert: marks it done, and LF Hub tells its sender. When it cannot be, an
    /// alert says so, since the app may not be open to show it.
    /// Fork: 👍 Yes or 👎 No on a question's alert answers it, the app unopened; it says so when it
    /// could not.
    func answer(_ page: PagePayload, emoji: String) async {
        guard !(await PhonePagerInbox.shared.answer(page.pageID, emoji: emoji)) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Not answered"
        content.body = "\(Storage.shared.pagerSettings.value.label(for: page.from) ?? page.fromName): \(page.text ?? "Page"). Open Pager to answer."
        content.sound = .default
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: "lfpage-answer-\(page.id)", content: content, trigger: nil))
    }

    func done(_ page: PagePayload) async {
        guard case let .failed(why) = await PhonePagerInbox.shared.markDone(page.pageID) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Not marked done"
        content.body = "\(Storage.shared.pagerSettings.value.label(for: page.from) ?? page.fromName): \(page.text ?? "Page"). \(why)."
        content.sound = .default
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: "lfpage-done-\(page.id)", content: content, trigger: nil))
    }

    /// A page's alert, or a message's, was opened on the iPhone: LoopFollow opens its chat
    /// (PhonePagerRoute), and its voice message plays there, out loud, once, within five minutes of
    /// the page, as on the watch. Later, or once played, it waits in the chat, which plays it all day.
    func opened(_ page: PagePayload) async {
        PhonePagerInbox.shared.markRead([page.id], via: "opened")
        PhonePagerRoute.shared.open(page)
        guard let voice = page.voice, !PagerAppGroup.wasPlayed(page.id), PagerVoiceFiles.playable(page) else { return }
        PagerVoiceFiles.removeOld()
        defer { PagerVoiceFiles.remove(pageID: page.id) }
        guard let file = await PagerVoiceFiles.fetch(voice, pageID: page.id, hubURL: Storage.shared.hubURL.value),
              let clip = try? Data(contentsOf: file)
        else { return }
        // Kept for the chat, which plays it again from there without asking LF Hub.
        let kept = PagerChatVoice.save(clip, for: page.id) ?? file
        if PhonePagerChatPlayer.shared.play(kept, id: PagerID.normalized(page.id)) { PagerAppGroup.markPlayed(page.id) }
    }
}

/// Fork: Siri, the Shortcuts app and the Action button learn this iPhone's Pager people as its
/// buttons change ("Page Mom in LoopFollow").
enum PagerShortcuts {
    static func update() {
        #if !targetEnvironment(macCatalyst)
            LoopFollowAppShortcuts.updateAppShortcutParameters()
        #endif
    }
}

#if !targetEnvironment(macCatalyst)
    /// Fork: a person Pager pages, for Siri, Shortcuts and the Action button: one of this iPhone's
    /// Pager buttons, a person or Everyone.
    struct PagerPersonEntity: AppEntity {
        static var typeDisplayRepresentation: TypeDisplayRepresentation = "Pager Person"
        static var defaultQuery = PagerPersonQuery()

        let id: String
        let name: String

        var displayRepresentation: DisplayRepresentation {
            DisplayRepresentation(title: "\(name)")
        }
    }

    struct PagerPersonQuery: EntityQuery {
        func entities(for identifiers: [String]) async throws -> [PagerPersonEntity] {
            await Self.people().filter { identifiers.contains($0.id) }
        }

        func suggestedEntities() async throws -> [PagerPersonEntity] {
            await Self.people()
        }

        @MainActor
        private static func people() -> [PagerPersonEntity] {
            Storage.shared.pagerSettings.value.buttons.map { button in
                PagerPersonEntity(id: button.target, name: button.label.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    /// Fork: "Page Mom in LoopFollow": pages one of this iPhone's Pager people, or Everyone, through LF
    /// Hub, at once: asking Siri, or running it from Shortcuts or the Action button, is as deliberate a
    /// step as a press on Pager's button.
    struct PagerPageIntent: AppIntent {
        static var title: LocalizedStringResource = "Page Someone"
        static var description = IntentDescription("Pages a person, or everyone, with LoopFollow's Pager.")

        @Parameter(title: "Person", requestValueDialog: "Who should LoopFollow page?")
        var person: PagerPersonEntity

        static var parameterSummary: some ParameterSummary {
            Summary("Page \(\.$person)")
        }

        func perform() async throws -> some IntentResult & ProvidesDialog {
            switch await PhonePager.shared.page(to: person.id, minutes: PagerWindow.plain) {
            case .sent:
                return .result(dialog: "Paged \(person.name).")
            case let .failed(why):
                return .result(dialog: "Couldn't page \(person.name). \(why)")
            }
        }
    }
#endif

/// Fork: what the app's badge shows in LF Hub mode, on this iPhone or Mac: BG, or this person's
/// unread pages and messages across their chats. LF Hub sets the badge either way; the choice goes
/// to it with the client settings (`lfBadge`), and it sends the count as Pager changes.
enum PagerBadge {
    enum Shows: String, Codable, CaseIterable {
        case bg
        case pager
    }

    private static let storeKey = "appBadgeShows"
    private static let clientSettingKey = "lfBadge"

    static let shows = StorageValue<Shows>(key: storeKey, defaultValue: .bg)

    /// For HubClient.currentClientSettings(), which may run off the main thread: read from the
    /// defaults as StorageValue keeps it.
    static func addClientSetting(to settings: inout [String: Any]) {
        let stored = UserDefaults.standard.data(forKey: storeKey).flatMap { try? JSONDecoder().decode(Shows.self, from: $0) }
        settings[clientSettingKey] = (stored ?? .bg).rawValue
    }
}

/// Fork: under Display App Badge, in LF Hub mode with Pager: whether the badge shows BG or the unread
/// pages across this person's chats.
struct PagerBadgePicker: View {
    let hubMode: Bool
    @ObservedObject private var appBadge = Storage.shared.appBadge
    @ObservedObject private var shows = PagerBadge.shows

    var body: some View {
        if hubMode, appBadge.value, HubClient.shared.pagerAvailable {
            Picker("Badge Shows", selection: $shows.value) {
                Text("BG").tag(PagerBadge.Shows.bg)
                Text("Unread Pages").tag(PagerBadge.Shows.pager)
            }
        }
    }
}

/// Fork: a Pager alert opened on the iPhone or the Mac opens LoopFollow on its chat, as a message's
/// notification opens its conversation in Messages: Remote, where Pager is, from its tab or from the
/// Menu, and the conversation the alert belongs in (PagerConversation.chat(for:)).
@MainActor
final class PhonePagerRoute: ObservableObject {
    static let shared = PhonePagerRoute()

    /// The alert whose chat Pager opens, until it does.
    @Published var page: PagePayload?
    /// Remote is in the Menu, not a tab of its own: the Menu opens it (MoreMenuView).
    @Published var remoteInMenu = false

    func open(_ page: PagePayload) {
        // Whatever covers the tabs goes, so Pager shows.
        UIApplication.shared.topMost?.dismiss(animated: true)
        if let tab = Storage.shared.orderedTabBarItems().prefix(4).firstIndex(of: .remote) {
            Observable.shared.selectedTabIndex.value = tab
        } else {
            Observable.shared.selectedTabIndex.value = 4
            remoteInMenu = true
        }
        self.page = page
    }
}

/// Fork: plays voice messages in the chat on the iPhone and the Mac, one at a time, out loud even with
/// the iPhone silenced, as an opened page's does: a tap plays one, its clip fetched from LF Hub the
/// first time and kept for its day (PagerChatVoice), and a tap again stops it.
@MainActor
final class PhonePagerChatPlayer: ObservableObject {
    static let shared = PhonePagerChatPlayer()

    struct Playing: Equatable {
        let id: String
        let start: Date
        let length: TimeInterval
    }

    @Published private(set) var playing: Playing?
    /// The message whose clip is on its way from LF Hub.
    @Published private(set) var loading: String?
    /// Messages that could not play when last tapped.
    @Published private(set) var failed: Set<String> = []
    private var ending: Task<Void, Never>?

    /// How message `id`'s voice row shows.
    func phase(_ id: String) -> PagerVoiceRow.Phase {
        if let playing, playing.id == id { return .playing(start: playing.start, length: playing.length) }
        if loading == id { return .loading }
        return failed.contains(id) ? .failed : .idle
    }

    /// Plays the message's voice message, or stops it while it plays.
    func toggle(_ message: PagerMessage) {
        if playing?.id == message.id {
            stop()
            return
        }
        guard loading == nil else { return }
        let id = message.id
        loading = id
        Task {
            let file = await Self.clip(id)
            loading = nil
            if let file, play(file, id: id) { failed.remove(id) } else { failed.insert(id) }
        }
    }

    /// Plays the clip at `file` as message `id`'s; false when it cannot.
    @discardableResult
    func play(_ file: URL, id: String) -> Bool {
        guard let length = PhonePagerRecorder.shared.play(file) else { return false }
        playing = Playing(id: id, start: Date(), length: length)
        ending?.cancel()
        ending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(length * 1_000_000_000))
            guard !Task.isCancelled, let self, self.playing?.id == id else { return }
            self.playing = nil
        }
        return true
    }

    func stop() {
        ending?.cancel()
        if playing != nil { PhonePagerRecorder.shared.stopPlaying() }
        playing = nil
    }

    /// The message's clip: kept since it last played, or fetched from LF Hub now.
    private static func clip(_ id: String) async -> URL? {
        if let saved = PagerChatVoice.saved(id) { return saved }
        guard let data = try? await HubClient.shared.pagerVoice(id) else { return nil }
        return PagerChatVoice.save(data, for: id)
    }
}

/// Fork: this phone's person's pages and replies of the last day, as LF Hub lists them, for Pager on
/// the iPhone: its badges, its conversations, and marking pages done.
@MainActor
/// Fork: Pager on a Mac, which may stay on with a chat open where no one is. What comes into the chat
/// on screen there is read only once its person acts in LoopFollow after it came: moves the pointer over
/// it, clicks, scrolls or types. An iPhone locks itself, so a chat on screen there is enough.
final class PagerPresence: NSObject, UIGestureRecognizerDelegate {
    static let shared = PagerPresence()

    private let lock = NSLock()
    private var lastInput = Date.distantPast
    private var lastSignal = Date.distantPast
    /// When each message first reached this Mac, by id.
    private var arrivals: [String: Date] = [:]
    /// The windows watched for input, on the main thread.
    private var watched = Set<ObjectIdentifier>()

    /// Sent as the person acts in LoopFollow, at most twice a second.
    let acted = PassthroughSubject<Void, Never>()

    /// Notes when the messages of `conversation` new here came.
    func arrived(_ conversation: PagerConversation) {
        guard HubClient.isMac else { return }
        let now = Date()
        lock.withLock {
            for message in conversation.messages where arrivals[message.id] == nil {
                arrivals[message.id] = now
            }
        }
    }

    /// The person acted on this Mac after message `id` came here.
    func actedSince(_ id: String) -> Bool {
        lock.withLock {
            guard let came = arrivals[id] else { return false }
            return lastInput > came
        }
    }

    /// The person moved the pointer, clicked, scrolled or typed in LoopFollow.
    func note() {
        let now = Date()
        let signal = lock.withLock { () -> Bool in
            lastInput = now
            guard now.timeIntervalSince(lastSignal) >= 0.5 else { return false }
            lastSignal = now
            return true
        }
        if signal { acted.send() }
    }

    /// Watches LoopFollow's windows on a Mac for its person's input, never in the way of it.
    func watchWindows() {
        guard HubClient.isMac else { return }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where watched.insert(ObjectIdentifier(window)).inserted {
                let hover = UIHoverGestureRecognizer(target: self, action: #selector(input))
                let press = UILongPressGestureRecognizer(target: self, action: #selector(input))
                press.minimumPressDuration = 0
                let scroll = UIPanGestureRecognizer(target: self, action: #selector(input))
                scroll.allowedScrollTypesMask = .all
                for recognizer in [hover, press, scroll] as [UIGestureRecognizer] {
                    recognizer.cancelsTouchesInView = false
                    recognizer.delaysTouchesBegan = false
                    recognizer.delaysTouchesEnded = false
                    recognizer.delegate = self
                    window.addGestureRecognizer(recognizer)
                }
            }
        }
    }

    @objc private func input() { note() }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
        true
    }

    /// A click, a scroll or the pointer moving counts as input. Only the pointer's watcher goes on
    /// from here, so the others never take a click or a scroll from LoopFollow's own controls.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive _: UIEvent) -> Bool {
        note()
        return recognizer is UIHoverGestureRecognizer
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive _: UITouch) -> Bool {
        note()
        return recognizer is UIHoverGestureRecognizer
    }
}

final class PhonePagerInbox: ObservableObject {
    static let shared = PhonePagerInbox()

    @Published private(set) var conversation: PagerConversation?
    private var loading = false
    private var loadAgain = false

    enum DoneResult: Equatable {
        case done
        /// Someone had marked it done already: their name on LF Hub.
        case already(String?)
        /// Its sender had canceled it.
        case canceled
        case failed(String)
    }

    enum CancelResult: Equatable {
        case canceled
        /// One of the people it went to had marked it done: their name on LF Hub.
        case done(String?)
        case failed(String)
    }

    /// Pages and replies LF Hub was told this person read, so each is told once.
    private var readSent: Set<String> = []

    /// Tells LF Hub this person read these pages and replies, each once; those it could not take
    /// go again next time.
    /// Fork: `via` says how, for LF Hub's log: "chat", in the conversation on screen, or "opened", its
    /// alert opened.
    func markRead(_ ids: [String], via: String) {
        let new = Array(Set(ids.map { PagerID.normalized($0) }).subtracting(readSent))
        guard !new.isEmpty, HubClient.shared.pagerAvailable else { return }
        readSent.formUnion(new)
        PagerReplies.removeAlerts(for: new) // Fork: read here, so their alerts go, as in Messages
        Task {
            do {
                try await HubClient.shared.pagerRead(new, via: via)
            } catch {
                readSent.subtract(new)
            }
        }
    }

    /// Reads the conversation from LF Hub again; a read asked for while one runs follows it. The open
    /// app's bundle asks for one as soon as Pager changes on LF Hub, so nothing else needs to.
    func load() {
        guard HubClient.shared.pagerAvailable else { return }
        guard !loading else {
            loadAgain = true
            return
        }
        loading = true
        Task {
            repeat {
                loadAgain = false
                if let fresh = try? await HubClient.shared.pagerMessages() {
                    await PagerPresence.shared.arrived(fresh) // Fork: on a Mac, when each message came
                    conversation = fresh
                }
            } while loadAgain
            loading = false
        }
    }

    /// This person's tapback on a message: `emoji`, or off with nil. It shows at once; LF Hub tells
    /// whoever sent the message, or, on one's own, those it went to.
    func react(_ id: String, emoji: String?) async -> Bool {
        let before = conversation
        conversation = conversation?.reacting(id, emoji: emoji)
        do {
            try await HubClient.shared.pagerReact(id, emoji: emoji)
            return true
        } catch {
            conversation = before
            return false
        }
    }

    /// Fork: answers page `pageID` yes or no, 👍 or 👎: LF Hub marks it done with the answer and tells
    /// its sender, and its alert here goes.
    func answer(_ pageID: String, emoji: String) async -> Bool {
        guard await react(pageID, emoji: emoji) else { return false }
        PagerReplies.removeAlert(pageID: pageID)
        conversation = conversation?.markingDone(pageID, name: "You")
        return true
    }

    /// The pages from `button`'s person, or from anyone with everyone, still to be marked done here.
    func open(for button: PagerButton) -> [PagerMessage] {
        conversation?.open(for: button) ?? []
    }

    /// Marks page `pageID` done: LF Hub tells its sender, and its alert here goes. A page someone
    /// else marked done first counts as done.
    @discardableResult
    func markDone(_ pageID: String) async -> DoneResult {
        let result: DoneResult
        do {
            let answer = try await HubClient.shared.pagerDone(pageID)
            if let ended = answer.ended {
                result = .failed(ended == "replaced" ? "Replaced by a newer message" : "Expired. Check before acting")
            } else {
                result = answer.canceled ? .canceled : answer.already ? .already(answer.by) : .done
            }
        } catch {
            result = .failed(Self.why(error, refused: "Not a page to you"))
        }
        switch result {
        case .done, .already, .canceled:
            PagerReplies.removeAlert(pageID: pageID)
            conversation = conversation?.markingDone(pageID, name: "You")
        case .failed:
            break
        }
        return result
    }

    /// Cancels page `pageID`, which this phone's person sent, while no one has marked it done: LF Hub
    /// tells the people it went to, as loud as the page.
    func cancel(_ pageID: String) async -> CancelResult {
        let result: CancelResult
        do {
            let answer = try await HubClient.shared.pagerCancel(pageID)
            result = answer.canceled ? .canceled : .done(answer.doneBy)
        } catch {
            result = .failed(Self.why(error, refused: "Not a page you sent"))
        }
        if result == .canceled { conversation = conversation?.markingCanceled(pageID) }
        return result
    }

    /// Why LF Hub did not take a Done or a cancel, in a few words.
    private static func why(_ error: Error, refused: String) -> String {
        guard let error = error as? HubClient.HubError else { return "No connection to LF Hub" }
        switch error {
        case .notConnected: return "Not on LF Hub"
        case let .http(code, _) where code == 403: return refused
        case let .http(code, _) where code == 404: return "More than a day old"
        case let .http(code, _) where code == 429: return "Too many. Wait a minute"
        default: return "No connection to LF Hub"
        }
    }
}

/// Fork: Pager voice on the iPhone and the Mac: the chirp as a press counts, then the message,
/// recorded while the Pager button stays down, listening for speech: AAC, one channel, 16 kHz, as the
/// watch records it, at most 30 seconds; and the ones that come in, played. The audio session goes
/// back as LoopFollow's alarm sounds give it back, so Silent Tune's loop keeps it and the app keeps
/// running in the background.
@MainActor
final class PhonePagerRecorder {
    static let shared = PhonePagerRecorder()

    nonisolated static let longest: TimeInterval = 30
    /// Shorter than this is not sent as a voice message.
    nonisolated static let shortest: TimeInterval = 0.2

    private var recorder: AVAudioRecorder?
    private var startedAt: Date?
    private var player: AVAudioPlayer?
    private var chirpPlayer: AVAudioPlayer?
    /// Starts recording once the chirp has played.
    private var recordTask: Task<Void, Never>?
    /// Reads the meter while recording.
    private var meterTask: Task<Void, Never>?
    /// How long the meter has read speech, and the loudest it read, in dB.
    private var spoken: TimeInterval = 0
    private(set) var loudest: Float?

    /// Whether the message so far has had speech in it (PagerPress.speechLevel).
    var heardSpeech: Bool { spoken >= PagerPress.speechTime }

    private var file: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("pager-voice.m4a")
    }

    /// Whether Pager may use the microphone, asking the first time.
    func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    var microphoneGranted: Bool {
        AVAudioApplication.shared.recordPermission == .granted
    }

    /// A press counted: the chirp plays, and once it has, the message records, when Pager may use the
    /// microphone. Without it, the press goes as a page. One audio session for both, playing out of
    /// the speaker, so nothing changes over between them.
    func begin() {
        cancel()
        stopPlaying()
        let session = AVAudioSession.sharedInstance()
        let canRecord = microphoneGranted
        do {
            if canRecord {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                #if !targetEnvironment(macCatalyst)
                    // The taps that say the press counted, and the one that says it went, still come.
                    try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                #endif
            } else {
                try session.setCategory(.playback, mode: .default, options: .duckOthers)
            }
            try session.setActive(true)
        } catch {
            deactivate()
            return
        }
        playChirp()
        guard canRecord else {
            releaseAfterChirp()
            return
        }
        recordTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerPress.afterChirp * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self.recordTask = nil
            self.startRecording()
        }
    }

    private func playChirp() {
        guard let url = Bundle.main.url(forResource: "Pager_Beep", withExtension: "wav"),
              let player = try? AVAudioPlayer(contentsOf: url)
        else { return }
        player.volume = PagerPress.chirpVolume // Fork: quieter on the device that pages
        if player.play() { chirpPlayer = player }
    }

    /// Gives the audio session back, once the chirp has played.
    private func release() {
        if chirpPlayer?.isPlaying == true {
            releaseAfterChirp()
        } else {
            chirpPlayer = nil
            deactivate()
        }
    }

    /// The audio session goes back once the chirp has played, unless something else took it up.
    private func releaseAfterChirp() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerPress.afterChirp * 1_000_000_000))
            self.chirpPlayer = nil
            if self.recorder == nil, self.recordTask == nil, self.player == nil { self.deactivate() }
        }
    }

    /// Records until `finish` or `cancel`, at most `longest`, reading the meter for speech.
    private func startRecording() {
        chirpPlayer = nil
        try? FileManager.default.removeItem(at: file)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        guard let recorder = try? AVAudioRecorder(url: file, settings: settings) else {
            deactivate()
            return
        }
        recorder.isMeteringEnabled = true
        guard recorder.record(forDuration: Self.longest) else {
            deactivate()
            return
        }
        self.recorder = recorder
        startedAt = Date()
        meterTask = Task { @MainActor in
            while !Task.isCancelled, self.recorder === recorder {
                recorder.updateMeters()
                let level = recorder.averagePower(forChannel: 0)
                self.loudest = max(self.loudest ?? level, level)
                if level >= PagerPress.speechLevel { self.spoken += PagerPress.meterInterval }
                try? await Task.sleep(nanoseconds: UInt64(PagerPress.meterInterval * 1_000_000_000))
            }
        }
    }

    /// Stops: with `keep`, the clip and its length in milliseconds, or nil when nothing long enough
    /// was recorded; without it, the clip is dropped.
    func finish(keep: Bool) -> (clip: Data, ms: Int)? {
        stopListening()
        guard let recorder, let startedAt else {
            release()
            return nil
        }
        let seconds = min(Date().timeIntervalSince(startedAt), Self.longest)
        recorder.stop()
        self.recorder = nil
        self.startedAt = nil
        deactivate()
        guard keep, seconds >= Self.shortest, let clip = try? Data(contentsOf: file), !clip.isEmpty else {
            recorder.deleteRecording()
            return nil
        }
        try? FileManager.default.removeItem(at: file)
        return (clip, Int(seconds * 1000))
    }

    /// Stops the chirp's wait and any recording, and drops the clip.
    func cancel() {
        let waiting = recordTask != nil
        stopListening()
        spoken = 0
        loudest = nil
        guard let recorder else {
            if waiting { release() }
            return
        }
        recorder.stop()
        recorder.deleteRecording()
        self.recorder = nil
        startedAt = nil
        deactivate()
    }

    private func stopListening() {
        recordTask?.cancel()
        recordTask = nil
        meterTask?.cancel()
        meterTask = nil
    }

    /// Plays a voice message that came in, out loud even with the iPhone silenced, ducking other
    /// audio: how long it plays, or nil when it cannot. Not while recording.
    func play(_ url: URL) -> TimeInterval? {
        guard recorder == nil, let clip = try? Data(contentsOf: url),
              let player = try? AVAudioPlayer(data: clip, fileTypeHint: AVFileType.m4a.rawValue)
        else { return nil }
        stopPlaying()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: .duckOthers)
            try session.setActive(true)
        } catch {
            deactivate()
            return nil
        }
        player.volume = 1
        guard player.play() else {
            deactivate()
            return nil
        }
        self.player = player
        let length = player.duration + 0.5
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(length * 1_000_000_000))
            if self.player === player { self.stopPlaying() }
        }
        return player.duration
    }

    func stopPlaying() {
        guard let player else { return }
        player.stop()
        self.player = nil
        deactivate()
    }

    private func deactivate() {
        AlarmSound.releaseAudioSession()
    }
}

/// Fork: Pager on the iPhone, in the open space above Remote's buttons: the watch's Pager, the same
/// in a square of that space as on the watch's screen. Swipe up or down to switch buttons. The button
/// is Walkie-Talkie's, one button for both (PagerPress): a brush of it sends nothing; held a moment it
/// chirps and records, and let go on it, it goes, as a voice message or a page; slid off, nothing goes.
/// The message button opens the conversation, with pages to
/// mark ✅ Done and the Quick Messages; a badge counts a person's pages still open. Nothing shows, and
/// the space stays open, without LF Hub or Pager buttons.
struct PhonePagerArea: View {
    @ObservedObject private var stored = Storage.shared.pagerSettings
    @ObservedObject private var inbox = PhonePagerInbox.shared
    /// The square's side as last laid out with no keyboard up.
    @State private var settledSide: CGFloat = 0
    /// A keyboard is up, as the conversation's message field brings one. A square too small would
    /// take Pager away, closing the conversation Pager opens and starting Pager over. The Remote screen
    /// ignores the keyboard (TrioRemoteControlView), so it keeps its size; should anything else
    /// shrink it, the square keeps its size until the keyboard has gone. The keyboard's own
    /// notification can come after iOS has laid the screen out smaller, so this alone is not enough.
    @State private var keyboardUp = false

    var body: some View {
        if HubClient.shared.pagerAvailable, HubClient.isMac, let conversation = inbox.conversation,
           conversation.me == nil
        {
            // A Mac no one has claimed pages no one.
            Text("To use Pager on this Mac, claim it from your iPhone, under Settings → LF Hub → Other Devices.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Claimed, LF Hub's bundle tells of it at once, and Pager shows.
        } else if HubClient.shared.pagerAvailable, !stored.value.buttons.isEmpty {
            GeometryReader { space in
                let available = min(space.size.width, space.size.height)
                let side = keyboardUp ? max(settledSide, available) : available
                let shown = side >= 150
                // Wider than tall where there's room: the name, message button and dots go beside
                // the button rather than above and below it, and the button grows into the space.
                let width = min(space.size.width, max(side, 150) * 1.35)
                ZStack {
                    // Too small to show, the square stays in place, hidden: taking it away would
                    // close the conversation it opens, and the keyboard with it.
                    PhonePagerView(settings: stored.value, side: max(side, 150), width: max(width, max(side, 150)))
                        .frame(width: max(width, max(side, 150)), height: max(side, 150))
                        .opacity(shown ? 1 : 0)
                        .allowsHitTesting(shown)
                        .accessibilityHidden(!shown)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { if !keyboardUp { settledSide = available } }
                .onChange(of: available) { _, new in
                    if !keyboardUp { settledSide = new }
                }
            }
            .padding(.horizontal)
            // Fork: on the iPhone, Pager reaches a little into the space below it, toward the buttons,
            // so its button can be larger; the Mac keeps its square.
            .padding(.bottom, HubClient.isMac ? 0 : -10)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboardUp = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                keyboardUp = false
            }
        } else {
            Spacer()
        }
    }
}

/// Fork: the watch's Pager (PagerView in the watch app), on the iPhone, at `side` points square.
/// Sizes are the watch's, on its 205 pt wide screen, scaled to the square.
private struct PhonePagerView: View {
    let settings: PagerSettings
    let side: CGFloat
    /// The area's width: `side` for the watch's square, more for a wider area, where the button
    /// grows and the rest goes beside it.
    var width: CGFloat? = nil
    @ObservedObject private var inbox = PhonePagerInbox.shared
    @ObservedObject private var route = PhonePagerRoute.shared

    /// The target of the button in the middle.
    @State private var selection: String?
    /// The middle button is touched, the press not yet counting.
    @State private var holdStart: Date?
    /// The press counts, since then: the chirp plays, and the voice message records.
    @State private var recordStart: Date?
    /// When the touch that now counts began, to tell a page from a voice message.
    @State private var pressStart: Date?
    /// What went last: a voice message, or a page.
    @State private var sentVoice = false
    /// What the next page carries: a preset; nil for a page alone. It goes back to nil once a page
    /// carries it, so nothing goes twice by accident.
    @State private var armed: PagerPreset?
    @State private var phase: Phase = .ready
    @State private var holdTask: Task<Void, Never>?
    @State private var showMessages = false
    /// A word on the button for a moment: a voice message dropped, or too short to send.
    @State private var notice: PhonePagerNotice?
    /// The name at the top right as laid out: one line, or two for a long one.
    @State private var nameSize: CGSize = .zero
    /// When this screen last redrew for a page whose window ended.
    @State private var tick = Date()

    private enum Phase: Equatable {
        case ready
        case sending
        case sent
        case failed(String)
    }

    private var buttons: [PagerButton] { settings.buttons }
    private var current: PagerButton? { buttons.first { $0.target == selection } ?? buttons.first }
    /// Points on the watch's 205 pt screen, in the square.
    private var k: CGFloat { side / 205 }
    /// The button: in the room above the message button, as large as it fits; in a wider area larger,
    /// leaving room each side for the dots.
    private var d: CGFloat { layout.d }
    /// How far the button sits below the middle of that room, clear of the name above it.
    private var drop: CGFloat { layout.drop }
    private var ringRoom: CGFloat { 8 * k }
    /// The strip along the bottom, under the button, for the message button, and beside it why a page
    /// did not go.
    private var bottomZone: CGFloat { (tight ? 38 : 50) * k }
    /// Fork: on the iPhone, where the screen around Pager is black too, the name sits higher and the
    /// message button and the chips lower, nearer the edges, and the button grows into the room; the
    /// Mac keeps its rounded square, as the watch's screen.
    private var tight: Bool { !HubClient.isMac }
    /// Fork: from the top to the name, and from the bottom to the message button and the chips.
    private var nameTop: CGFloat { (tight ? -11 : 16) * k }
    private var bottomEdge: CGFloat { (tight ? 3 : 14) * k }

    /// The name at the top right never runs over the button or its ring: where it reaches over them,
    /// the button moves down into the room under it, and, without enough room there, grows smaller,
    /// as little as it must. A short name, clear of the button, changes nothing.
    private var layout: (d: CGFloat, drop: CGFloat) {
        let w = width ?? side
        let h = side - bottomZone
        var size = max(h * 0.62, min(h - 2 * ringRoom - 6 * k, w - 104 * k)).rounded()
        let nameBottom = nameTop + nameSize.height + (tight ? 3 : 5) * k
        let nameLeft = w - 17 * k - nameSize.width
        for _ in 0 ..< 24 {
            let r = size / 2 + ringRoom
            let dx = max(0, nameLeft - w / 2)
            // The ring's top under the name's left edge, or its very top where the name reaches past it.
            let needed = dx >= r || nameSize == .zero ? 0 : max(0, nameBottom - (h / 2 - (r * r - dx * dx).squareRoot()))
            let room = max(0, h / 2 - r - 2 * k)
            if needed <= room || size <= h * 0.5 { return (size, min(needed, room)) }
            size -= 3 * k
        }
        return (size, 0)
    }

    /// As wide as a name may run before it wraps onto a second line.
    private var nameWidth: CGFloat { (width ?? side) * (tight ? 0.66 : 0.55) }

    var body: some View {
        let _ = tick
        carousel
            .overlay(alignment: .trailing) {
                dots.padding(.trailing, 7 * k).allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                footer.padding(.bottom, (tight ? 6 : 16) * k)
            }
            .overlay(alignment: .bottomTrailing) {
                // Beside the message button: what the next page carries, or why the last one did not go.
                if holdStart == nil, recordStart == nil, let current {
                    Group {
                        if case let .failed(why) = phase {
                            Text(why)
                                .font(.system(size: 13 * k))
                                .foregroundStyle(.red)
                                .lineLimit(2)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            presetChips(current)
                        }
                    }
                    .frame(width: (width ?? side) - 66 * k, height: 34 * k)
                    .padding(.trailing, 8 * k)
                    .padding(.bottom, bottomEdge)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if holdStart == nil, recordStart == nil {
                    messageButton
                        .padding(.leading, 16 * k)
                        .padding(.bottom, bottomEdge)
                }
            }
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: side * (tight ? 0.08 : 0.2), style: .continuous))
            // Fork: the name goes on outside the clip, so on the iPhone it can sit up in the space over
            // Pager, under the title, and the button grows into the room it leaves.
            .overlay(alignment: .topTrailing) {
                // A long name wraps onto a second line, and the button makes way for it. Fork: on the
                // iPhone it stays on one line, shrinking a little if it must, so it never takes the
                // button's room.
                Text(current.map(name) ?? "")
                    .font(.system(size: 17 * k, weight: .medium))
                    .foregroundStyle(Color(pagerHex: PagerColors.shades(current?.color ?? PagerColors.yellow).name))
                    .multilineTextAlignment(.trailing)
                    .lineLimit(tight ? 1 : 2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: nameWidth, alignment: .trailing)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { nameSize = $0 }
                    .padding(.top, nameTop)
                    .padding(.trailing, 17 * k)
                    .allowsHitTesting(false)
            }
            .environment(\.colorScheme, .dark)
            .onAppear {
                phase = .ready
                if selection == nil { selection = buttons.first?.target }
                // Asks for the microphone before the first hold, as the watch does.
                Task { _ = await PhonePagerRecorder.shared.microphoneAllowed() }
                openRoutedChat()
                PagerShortcuts.update()
            }
            // An opened Pager alert opens its chat, once the conversation tells where it belongs.
            .onChange(of: route.page) { _, _ in openRoutedChat() }
            .onReceive(inbox.$conversation) { _ in openRoutedChat() }
            .onDisappear {
                endHold()
            }
            .onChange(of: buttons) { _, _ in
                if !buttons.contains(where: { $0.target == selection }) { selection = buttons.first?.target }
                PagerShortcuts.update()
            }
            .onChange(of: selection) { _, _ in
                endHold()
                if phase != .sending { phase = .ready }
            }
            #if targetEnvironment(macCatalyst)
                // On a Mac, Space with Pager in front is the button: a tap of it sends nothing, held a
                // moment it chirps and records, and letting go sends.
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(keys: [.space], phases: [.down, .up]) { press in
                    guard let current else { return .ignored }
                    if press.phase == .down {
                        pressBegan(current)
                    } else if recordStart != nil {
                        release(current)
                    } else {
                        pressEnded(current)
                    }
                    return .handled
                }
            #endif
            // The conversation slides in from the side, as one does in Messages, and a swipe from the
            // left edge takes it back. A message sent there stays there, with how it went.
            .navigationDestination(isPresented: $showMessages) {
                if let current {
                    PhonePagerConversationView(button: current, name: name(current), settings: settings)
                        .id(current.target)
                }
            }
            // The badges and conversations stay current while Pager shows, read again as LF Hub's
            // bundle tells of each change, a Done that reached this person's watch included.
            .task { if inbox.conversation == nil { inbox.load() } }
            // When this person's open page's window ends, the chip under the button lets it go.
            .task(id: inbox.conversation?.nextEnd) {
                if await PagerClock.waited(until: inbox.conversation?.nextEnd) { tick = Date() }
            }
    }

    /// Opens the chat of the Pager alert opened last (PhonePagerRoute), on its button: Everyone's,
    /// or the person's. A reply, a Done or a tapback waits for the conversation, which tells where
    /// the message it is about is. Without a button for that chat, Pager shows as it is.
    private func openRoutedChat() {
        guard let page = route.page, page.all || page.about == nil || inbox.conversation != nil else { return }
        route.page = nil
        let target = inbox.conversation?.chat(for: page) ?? (page.all ? PagerButton.everyone : page.from)
        guard let button = buttons.first(where: { $0.target == target }) else { return }
        selection = button.target
        showMessages = true
    }

    // MARK: The carousel

    private var carousel: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(buttons) { button in
                    chip(button)
                        .offset(y: drop - bottomZone / 2)
                        .frame(maxWidth: .infinity)
                        .frame(height: side)
                        .id(button.target)
                        .scrollTransition(.interactive, axis: .vertical) { content, phase in
                            content
                                .scaleEffect(1 - 0.2 * abs(phase.value))
                                .opacity(1 - 0.55 * abs(phase.value))
                                .rotation3DEffect(.degrees(-35 * phase.value), axis: (x: 1, y: 0, z: 0),
                                                  perspective: 0.5)
                        }
                }
            }
            .frame(maxWidth: .infinity)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $selection, anchor: .center)
        .scrollDisabled(recordStart != nil)
        // A longer or shorter name moves the button smoothly.
        .animation(.easeOut(duration: 0.2), value: nameSize)
    }

    private func chip(_ button: PagerButton) -> some View {
        let isCurrent = button.target == current?.target
        return Button {
            if !isCurrent {
                withAnimation { selection = button.target }
            } else if recordStart != nil {
                // Let go on the button once the press counts: it goes. A brush of it sends nothing.
                release(button)
            }
        } label: {
            face(button, isCurrent: isCurrent)
                .overlay(alignment: .topTrailing) { badge(inbox.open(for: button).count) }
                .padding(ringRoom)
                .overlay { if isCurrent { ring } }
        }
        // The button's own pressed state is the press. No gesture goes on the button: one would keep
        // a swipe that starts on it from turning the carousel.
        .buttonStyle(PhonePressReporting { pressed in
            guard isCurrent else { return }
            if pressed {
                pressBegan(button)
            } else {
                pressEnded(button)
            }
        })
        .frame(width: d + 2 * ringRoom, height: d + 2 * ringRoom)
    }

    /// How many of the button's person's pages are still open, on the button's edge, up and to the
    /// right, as on an app's icon; nothing for none.
    @ViewBuilder
    private func badge(_ count: Int) -> some View {
        if count > 0 {
            let size = 22 * k
            Text(count > 9 ? "9+" : "\(count)")
                .font(.system(size: 13 * k, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 6 * k)
                .frame(minWidth: size, minHeight: size)
                .background(Capsule().fill(Color.red))
                .offset(x: size / 2 - d * 0.146, y: d * 0.146 - size / 2)
                .allowsHitTesting(false)
                .accessibilityLabel("\(count) open")
        }
    }

    private func face(_ button: PagerButton, isCurrent: Bool) -> some View {
        let failed: Bool = if isCurrent, case .failed = phase { true } else { false }
        let recording = isCurrent && recordStart != nil
        let pressed = isCurrent && (holdStart != nil || phase == .sending)
        return PagerFace(hex: button.color, diameter: d, top: top(isCurrent: isCurrent),
                         curve: curve(isCurrent: isCurrent), failed: failed, recording: recording) { ink in
            middle(isCurrent: isCurrent, ink: ink)
        }
        .scaleEffect(pressed || recording ? 0.95 : 1)
        .brightness(pressed ? -0.08 : 0)
        .animation(.easeOut(duration: 0.15), value: pressed || recording)
    }

    private func top(isCurrent: Bool) -> String {
        guard isCurrent else { return "HOLD TO TALK" }
        if recordStart != nil { return "RECORDING" }
        return phase == .sending || phase == .sent ? "" : "HOLD TO TALK"
    }

    private func curve(isCurrent: Bool) -> String {
        // While waiting, what a push does: send the preset picked under it, or page.
        guard isCurrent else { return "PUSH TO PAGE" }
        if recordStart != nil { return "LET GO TO SEND" }
        if let notice, notice.until > Date() { return notice.text }
        switch phase {
        case .ready, .failed: return armed == nil ? "PUSH TO PAGE" : "PUSH TO SEND"
        case .sending: return "SENDING"
        case .sent: return sentVoice ? "VOICE SENT" : "SENT"
        }
    }

    /// Under the button, a row that scrolls: first, while a page of this person's to the button's
    /// person is open, its countdown and how it is going, which opens the messages; then Page only and
    /// the presets, the one the next page carries filled in the button's color; then Type…, which opens
    /// the messages to say or type one.
    private func presetChips(_ button: PagerButton) -> some View {
        let me = inbox.conversation?.me
        let mine = inbox.conversation?.waiting(for: button).first
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7 * k) {
                if let mine {
                    Button {
                        showMessages = true
                    } label: {
                        HStack(spacing: 6 * k) {
                            if let expiresAt = mine.expiresAt {
                                PagerCountdownRing(start: mine.at, end: expiresAt, size: 26 * k,
                                                   color: PagerSettingsView.color(button.color))
                            } else {
                                Image(systemName: "hourglass")
                                    .foregroundStyle(.orange)
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(mine.summary)
                                    .font(.system(size: 12 * k, weight: .semibold))
                                    .lineLimit(1)
                                Text(mine.delivery(me: me, settings: settings) ?? "Sent")
                                    .font(.system(size: 10 * k))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.leading, 4 * k)
                        .padding(.trailing, 10 * k)
                        .frame(height: 34 * k)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(mine.summary), \(mine.delivery(me: me, settings: settings) ?? "Sent")")
                }
                chip("Page only", on: armed == nil, hex: button.color) { armed = nil }
                ForEach(settings.presets) { preset in
                    chip(preset.text, on: armed == preset, hex: button.color) {
                        armed = armed == preset ? nil : preset
                    }
                }
                chip("Type…", on: false, hex: button.color) { showMessages = true }
            }
            .padding(.trailing, 8 * k)
        }
        .disabled(phase == .sending)
    }

    private func chip(_ title: String, on: Bool, hex: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14 * k, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 12 * k)
                .frame(height: 34 * k)
                .foregroundStyle(on ? (PagerColors.isLight(hex) ? Color.black : Color.white) : Color.white)
                .background(Capsule().fill(on ? PagerSettingsView.color(hex) : Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder
    private func middle(isCurrent: Bool, ink: Color) -> some View {
        if isCurrent, let recordStart {
            TimelineView(.periodic(from: recordStart, by: 0.5)) { context in
                let seconds = Int(min(context.date.timeIntervalSince(recordStart), PhonePagerRecorder.longest))
                VStack(spacing: d * 0.015) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: d * 0.2, weight: .semibold))
                    Text(String(format: "0:%02d", seconds))
                        .font(.system(size: d * 0.12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }
        } else if isCurrent, phase == .sending {
            ProgressView().tint(ink)
        } else if isCurrent, phase == .sent {
            Image(systemName: "checkmark").font(.system(size: d * 0.28, weight: .heavy))
        } else if isCurrent, case .failed = phase {
            Image(systemName: "exclamationmark.triangle").font(.system(size: d * 0.26, weight: .semibold))
        } else {
            PagerWalkieTalkie(d: d)
        }
    }

    /// Around the middle button while a voice message records: filling over the longest one can be.
    @ViewBuilder
    private var ring: some View {
        if let recordStart {
            progressRing(from: recordStart, over: PhonePagerRecorder.longest)
        }
    }

    private func progressRing(from start: Date, over seconds: TimeInterval) -> some View {
        TimelineView(.animation) { context in
            let progress = min(max(context.date.timeIntervalSince(start) / seconds, 0), 1)
            ZStack {
                Circle().stroke(.white.opacity(0.16), lineWidth: 4 * k)
                Circle().trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 4 * k, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(2 * k)
        }
    }

    /// While the press counts, in the message button's place: how to drop it. Why a page did not go
    /// out shows beside the message button.
    @ViewBuilder
    private var footer: some View {
        if recordStart != nil {
            Text("Slide off to cancel")
                .font(.system(size: 13 * k))
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
        }
    }

    private var messageButton: some View {
        Button {
            showMessages = true
        } label: {
            // The same chat button, in the same place, on every page, so it stays put as the pages
            // turn. On Everyone, the family's photos sit round it, as Messages shows a group.
            let people = current?.pagesEveryone == true ? buttons.filter { !$0.pagesEveryone } : []
            PagerGroupIcon(ids: people.map(\.target), size: 34 * k) { id, side in
                let person = people.first { $0.target == id }
                SenderAvatarView(name: person.map(name) ?? "", size: side,
                                 fallbackColor: PagerSettingsView.color(person?.color ?? PagerColors.purple))
            }
        }
        .buttonStyle(.plain)
        .disabled(phase == .sending)
        .accessibilityLabel("Messages")
    }

    @ViewBuilder
    private var dots: some View {
        if buttons.count > 1 {
            VStack(spacing: 4 * k) {
                ForEach(buttons, id: \.target) { button in
                    Circle()
                        .fill(button.target == current?.target ? Color.white : Color.white.opacity(0.35))
                        .frame(width: 5 * k, height: 5 * k)
                }
            }
        }
    }

    private func name(_ button: PagerButton) -> String {
        button.label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Pressing

    /// The touch begins: a tap, and the button darkens. Still down at `PagerPress.counts`, the press
    /// counts; let go sooner and it was a brush of the screen, and nothing goes.
    private func pressBegan(_ button: PagerButton) {
        guard holdStart == nil, recordStart == nil, phase != .sending else { return }
        notice = nil
        if case .failed = phase { phase = .ready }
        let start = Date()
        holdStart = start
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerPress.counts * 1_000_000_000))
            guard !Task.isCancelled, holdStart == start else { return }
            pressCounts(button, from: start)
        }
    }

    /// Let go, or the finger left the button, or a drag began. Before the press counts, it was a brush
    /// or a swipe, and nothing goes. Once it counts, a let-go on the button brings the button's
    /// action, which sends; without it in a moment, the finger slid off, and nothing goes.
    private func pressEnded(_ button: PagerButton) {
        if let start = holdStart {
            holdTask?.cancel()
            holdTask = nil
            holdStart = nil
            PagerPressLog.note(Date().timeIntervalSince(start), .brush)
            return
        }
        guard let started = recordStart else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerPress.slideOff * 1_000_000_000))
            guard recordStart == started else { return }
            cancelPress()
        }
    }

    /// A word on the button's lower edge for a moment.
    private func showNotice(_ text: String) {
        let shown = PhonePagerNotice(text: text, until: Date().addingTimeInterval(1.5))
        notice = shown
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if notice == shown { notice = nil }
        }
    }

    /// The press counts: a firmer tap, the chirp, the button turning red, and, once the chirp has
    /// played, the voice message recording, for at most 30 seconds.
    private func pressCounts(_ button: PagerButton, from start: Date) {
        holdTask = nil
        holdStart = nil
        pressStart = start
        let live = Date()
        recordStart = live
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        PhonePagerRecorder.shared.begin()
        let longest = PagerPress.afterChirp + PhonePagerRecorder.longest
        holdTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(longest * 1_000_000_000))
            guard !Task.isCancelled, recordStart == live else { return }
            release(button)
        }
    }

    /// Let go on the button while the press counts: it goes, as a voice message when the whole press
    /// reached `PagerPress.voice` or speech was heard, else as a page.
    private func release(_ button: PagerButton) {
        holdTask?.cancel()
        holdTask = nil
        guard recordStart != nil else { return }
        recordStart = nil
        let length = pressStart.map { Date().timeIntervalSince($0) } ?? PagerPress.counts
        pressStart = nil
        let recorder = PhonePagerRecorder.shared
        let wanted = length >= PagerPress.voice || recorder.heardSpeech
        let loudest = recorder.loudest
        let voice = recorder.finish(keep: wanted)
        PagerPressLog.note(length, voice == nil ? .page : .voice, loudest: loudest)
        send(button, voice: voice)
    }

    /// The finger slid off the button while the press counted: nothing goes.
    private func cancelPress() {
        holdTask?.cancel()
        holdTask = nil
        guard recordStart != nil else { return }
        let length = pressStart.map { Date().timeIntervalSince($0) } ?? PagerPress.counts
        let loudest = PhonePagerRecorder.shared.loudest
        PhonePagerRecorder.shared.cancel()
        recordStart = nil
        pressStart = nil
        PagerPressLog.note(length, .canceled, loudest: loudest)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        showNotice("CANCELED")
    }

    /// The carousel moved or Pager closed: the press stops, and nothing goes.
    private func endHold() {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
        pressStart = nil
        if recordStart != nil {
            PhonePagerRecorder.shared.cancel()
            recordStart = nil
        }
    }

    /// Pages `button`'s person with the preset picked, and the voice message if there is one, good for
    /// the preset's window; a page alone, or a voice message alone, for `PagerWindow.plain`.
    private func send(_ button: PagerButton, voice: (clip: Data, ms: Int)? = nil, text: String? = nil) {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
        sentVoice = voice != nil
        phase = .sending
        let carried = text == nil ? armed : nil
        let words = text ?? carried?.text
        let minutes = carried?.minutes ?? text.map { settings.preset(for: $0).minutes } ?? PagerWindow.plain
        Task { @MainActor in
            switch await PhonePager.shared.page(to: button.target, text: words, voice: voice, minutes: minutes) {
            case .sent:
                if let carried, armed == carried { armed = nil }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                phase = .sent
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if phase == .sent { phase = .ready }
            case let .failed(why):
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                phase = .failed(why)
            }
        }
    }
}

/// Fork: a word on the iPhone's Pager button for a moment.
private struct PhonePagerNotice: Equatable {
    let text: String
    let until: Date
}

/// Fork: the iPhone Pager's message button, and the Mac's: what is open with a button's person, or
/// Everyone, the family's, now, as cards, then today's pages and messages, one line each, newest first,
/// with how each ended. A page to this person still open shows who sent it, its countdown, and ✅ Done
/// (I'm on it for an ask); this person's own still open, how it is going, its countdown, a
/// nudge and Cancel. Touch and hold, or right click on a Mac, for ✅ and ❓, the Quick Replies, Reply…,
/// Copy and Cancel Page. The presets sit above the message field, each sending at once.
private struct PhonePagerConversationView: View {
    let button: PagerButton
    /// The button's name.
    let name: String
    let settings: PagerSettings

    @ObservedObject private var inbox = PhonePagerInbox.shared
    @ObservedObject private var player = PhonePagerChatPlayer.shared
    @State private var draft = ""
    @FocusState private var composing: Bool
    /// Messages sent from here until LF Hub's list has them: going, or why they did not go.
    @State private var outgoing: [Outgoing] = []
    /// Pages being marked done or canceled.
    @State private var marking: Set<String> = []
    /// Fork: pages being nudged, and those whose last nudge did not go.
    @State private var nudging: Set<String> = []
    @State private var nudgeFailed: Set<String> = []
    /// Why a page could not be marked done or canceled.
    @State private var problem: String?
    /// The page Cancel Page asks about.
    @State private var confirming: PagerMessage?
    /// The message the field's next message replies to, from Reply… on it.
    @State private var replyingTo: PagerMessage?
    /// Fork: messages count as read only while the app is in front.
    @Environment(\.scenePhase) private var scenePhase
    /// When this screen last redrew for a page whose window ended.
    @State private var tick = Date()

    var body: some View {
        let _ = tick
        let me = inbox.conversation?.me
        let chat = inbox.conversation?.chat(for: button) ?? []
        let going = outgoing.filter { !arrived($0) }
        let toDo = Array(chat.filter { canDone($0, me: me) }.reversed())
        let waiting = Array(chat.filter { $0.isOpen && $0.from == me }.reversed())
        let today = Array(chat.filter { $0.reply || !$0.isOpen }.reversed())
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !toDo.isEmpty || !waiting.isEmpty {
                    sectionTitle("Now")
                    ForEach(toDo, id: \.id) { message in
                        toDoCard(message, me: me)
                    }
                    ForEach(waiting, id: \.id) { message in
                        waitingCard(message, me: me)
                    }
                }
                if let problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                sectionTitle("Today")
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(going) { item in
                        outgoingRow(item)
                    }
                    ForEach(today, id: \.id) { message in
                        logRow(message, me: me)
                    }
                    if today.isEmpty, going.isEmpty {
                        Text(button.pagesEveryone
                            ? "Pages and messages to everyone show here, for a day."
                            : "Pages and messages between you and \(name) show here, for a day.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(14)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .animation(.easeOut(duration: 0.25), value: chat.map(\.id))
        }
        .background(Color(.systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
        // The message field sits below, as in Messages: in the list, its updates as pages load could
        // rebuild it and take the keyboard away.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let replyingTo {
                    replyBanner(replyingTo)
                } else {
                    quickMessages
                }
                composer
            }
        }
        .navigationTitle(name.isEmpty ? "Messages" : name)
        .navigationBarTitleDisplayMode(.inline)
        // The back button is "<" alone, as in Messages.
        .toolbarRole(.editor)
        .onChange(of: draft) { _, new in
            if new.count > PagerText.maxLength { draft = String(new.prefix(PagerText.maxLength)) }
            PagerPresence.shared.note() // Fork: typing here is acting here
        }
        // LF Hub's bundle tells the open app at once when a page comes, is read, done or canceled,
        // and the conversation is read again then; here only when it never was.
        .task { if inbox.conversation == nil { inbox.load() } }
        // While it shows, what comes into it comes in quietly, as in Messages.
        .onAppear {
            PagerOpenChat.target = button.target
            PagerPresence.shared.watchWindows() // Fork: on a Mac, what its person does there
            markShownRead(inbox.conversation)
        }
        .onDisappear { if PagerOpenChat.target == button.target { PagerOpenChat.target = nil } }
        // What shows here, sent to this person, they have now read: only while it is on screen.
        .onReceive(inbox.$conversation) { conversation in markShownRead(conversation) }
        // Fork: on a Mac, once they act there after it came.
        .onReceive(PagerPresence.shared.acted) { markShownRead(inbox.conversation) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { markShownRead(inbox.conversation) } }
        // A page whose window ends leaves Now for Today, then and there.
        .task(id: inbox.conversation?.nextEnd) {
            if await PagerClock.waited(until: inbox.conversation?.nextEnd) { tick = Date() }
        }
    }

    // MARK: Now

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 6)
            .padding(.leading, 4)
    }

    /// A page to this person, still open: who sent it and what, its countdown, and ✅ Done (I'm on it for
    /// an ask).
    private func toDoCard(_ message: PagerMessage, me: String?) -> some View {
        let hex = senderColor(message) ?? PagerColors.yellow
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(senderName(message))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PagerSettingsView.color(PagerColors.shades(hex).name))
                    Text(message.summary)
                        .font(.title2.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Sent \(PagerTime.short(message.at))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                countdown(message, hex: hex)
            }
            if let seconds = message.voiceSeconds {
                voiceRow(message, seconds: seconds)
            }
            if message.isQuestion {
                // Fork: a question, as "feel low?": 👍 Yes or 👎 No answers it.
                HStack(spacing: 10) {
                    ForEach(PagerTapback.answers, id: \.self) { emoji in
                        Button {
                            answer(message, with: emoji)
                        } label: {
                            Text(marking.contains(message.id) ? "…" : PagerTapback.answered(emoji))
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .controlSize(.large)
                        .disabled(marking.contains(message.id))
                    }
                }
            } else {
                Button {
                    markDone(message)
                } label: {
                    Text(marking.contains(message.id) ? "…" : (message.untilTaken ? "I'm on it" : "Done"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.large)
                .disabled(marking.contains(message.id))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .contextMenu { menu(message, me: me) }
    }

    /// This person's own page, still open: to whom and what, how it is going, its countdown, ❓ to
    /// nudge, and Cancel.
    private func waitingCard(_ message: PagerMessage, me: String?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.people(me: me, settings: settings))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(message.summary)
                        .font(.title2.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message.delivery(me: me, settings: settings) ?? "Sent")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                    // Fork: whether a nudge went, and when.
                    if nudgeFailed.contains(message.id) {
                        Label("Nudge not sent. Try again.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                    } else if let nudged = message.nudgedAt(by: me) {
                        Label("Nudged \(PagerTime.short(nudged))", systemImage: "questionmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 8)
                countdown(message, hex: button.color)
            }
            HStack(spacing: 10) {
                Button {
                    nudge(message)
                } label: {
                    Label(nudging.contains(message.id) ? "Nudging…"
                        : message.nudgedAt(by: me) == nil ? "Nudge" : "Nudge Again",
                        systemImage: "questionmark.circle")
                        .frame(maxWidth: .infinity)
                }
                // Fork: filled, as Send Bolus is: blue to nudge, red to cancel.
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.large)
                .disabled(nudging.contains(message.id))
                Button(role: .destructive) {
                    confirming = message
                } label: {
                    Label("Cancel", systemImage: "xmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                // Fork: the question comes from the Cancel button itself, by the hand that tapped it.
                .confirmationDialog("Cancel this page?", isPresented: Binding(
                    get: { confirming?.id == message.id },
                    set: { if !$0 { confirming = nil } }
                ), titleVisibility: .visible) {
                    Button("Cancel Page", role: .destructive) { cancel(message) }
                    Button("Keep", role: .cancel) {}
                } message: {
                    Text("Their alert changes to Canceled, quietly.")
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .contextMenu { menu(message, me: me) }
    }

    /// The countdown of a page with a window; an hourglass for an ask, open until someone takes it.
    @ViewBuilder
    private func countdown(_ message: PagerMessage, hex: String) -> some View {
        if let expiresAt = message.expiresAt {
            PagerCountdownRing(start: message.at, end: expiresAt, size: 52, color: PagerSettingsView.color(hex))
        } else if message.untilTaken {
            Image(systemName: "hourglass")
                .font(.title2)
                .foregroundStyle(.orange)
        }
    }

    private func voiceRow(_ message: PagerMessage, seconds: Int) -> some View {
        PagerVoiceRow(phase: player.phase(message.id), seconds: seconds, ink: .primary, size: 30, width: 110) {
            player.toggle(message)
        }
    }

    /// ❓ on one's own open page: those it went to get it again, as loud as a page. Each tap nudges, so
    /// one already there comes off first.
    private func nudge(_ message: PagerMessage) {
        guard !nudging.contains(message.id) else { return }
        problem = nil
        nudging.insert(message.id)
        nudgeFailed.remove(message.id)
        Task { @MainActor in
            if message.tapback(by: inbox.conversation?.me) == "❓" { _ = await inbox.react(message.id, emoji: nil) }
            let sent = await inbox.react(message.id, emoji: "❓")
            nudging.remove(message.id)
            if sent {
                // Fork: it went: the card says "Nudged" with the time.
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                nudgeFailed.insert(message.id)
            }
        }
    }

    // MARK: Today

    /// One line of today: when, who to whom, what, and how it ended, its tapbacks after it.
    private func logRow(_ message: PagerMessage, me: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(dot(message))
                .frame(width: 8, height: 8)
                .padding(.top, 7)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(PagerTime.short(message.at))  \(message.people(me: me, settings: settings))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(message.summary)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let seconds = message.voiceSeconds {
                    voiceRow(message, seconds: seconds)
                }
                if let outcome = outcome(message, me: me) {
                    Text(outcome)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(message.isDone ? Color.green : Color.secondary)
                }
                if !message.shownReactions.isEmpty {
                    Text(message.shownReactions.map { "\($0.emoji) \($0.person == me ? "You" : $0.name)" }.joined(separator: "  "))
                        .font(.caption)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu { menu(message, me: me) }
    }

    /// How it ended: done, canceled, replaced or expired; how one's own reply went.
    private func outcome(_ message: PagerMessage, me: String?) -> String? {
        if message.reply { return message.delivery(me: me, settings: settings) }
        return message.status(me: me, settings: settings)
    }

    private func dot(_ message: PagerMessage) -> Color {
        if message.reply { return .blue }
        if message.isDone { return .green }
        return .gray
    }

    /// Touched and held, or a right click on a Mac: ✅, which marks an open page done, and ❓, a nudge; a
    /// Quick Reply or one of your own to someone else's; copy it; cancel one of yours still open.
    @ViewBuilder
    private func menu(_ message: PagerMessage, me: String?) -> some View {
        Section {
            ForEach(PagerTapback.all, id: \.self) { emoji in
                Button {
                    react(message, with: emoji)
                } label: {
                    Text("\(emoji)  \(PagerTapback.name(emoji))\(message.tapback(by: me) == emoji ? "  ✓" : "")")
                }
            }
        }
        if message.from != me {
            Menu {
                ForEach(Array(settings.replies.enumerated()), id: \.offset) { _, reply in
                    Button(reply) { sendText(reply, replyingTo: message) }
                }
                Button {
                    replyingTo = message
                    composing = true
                } label: {
                    Label("Reply…", systemImage: "keyboard")
                }
            } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }
        }
        if let text = message.text, !text.isEmpty {
            Button {
                UIPasteboard.general.string = text
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }
        if message.isOpen, message.from == me {
            Button(role: .destructive) {
                confirming = message
            } label: {
                Label("Cancel Page", systemImage: "xmark.circle")
            }
        }
    }

    /// The sender's photo, set on LF Hub, else their initial in their Pager color, beside the last of
    /// a run of their messages, as in a group chat in Messages.
    @ViewBuilder
    private func avatar(_ message: PagerMessage, shown: Bool) -> some View {
        if shown {
            SenderAvatarView(name: senderName(message), size: 30,
                             fallbackColor: PagerSettingsView.color(senderColor(message) ?? PagerColors.purple))
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: 30, height: 30)
        }
    }

    /// The color of the sender's Pager button; nil without one.
    private func senderColor(_ message: PagerMessage) -> String? {
        settings.buttons.first { $0.target == message.from }?.color
    }

    private func senderName(_ message: PagerMessage) -> String {
        settings.label(for: message.from).flatMap { $0.isEmpty ? nil : $0 } ?? message.fromName
    }

    /// The page a reply answers, while the chat has it.
    private func answered(_ reply: PagerMessage) -> PagerMessage? {
        guard let about = reply.about else { return nil }
        return inbox.conversation?.messages.first { $0.id == about }
    }

    private func cancel(_ message: PagerMessage) {
        confirming = nil
        guard !marking.contains(message.id) else { return }
        marking.insert(message.id)
        problem = nil
        Task { @MainActor in
            let result = await inbox.cancel(message.id)
            marking.remove(message.id)
            switch result {
            case .canceled:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case let .done(name):
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                problem = "Already done by \(name ?? "someone")"
            case let .failed(why):
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                problem = why
            }
        }
    }

    private func markDone(_ message: PagerMessage) {
        guard !marking.contains(message.id) else { return }
        marking.insert(message.id)
        problem = nil
        Task { @MainActor in
            let result = await inbox.markDone(message.id)
            marking.remove(message.id)
            switch result {
            case .done:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .already:
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .canceled:
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                problem = "Canceled by its sender"
            case let .failed(why):
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                problem = why
            }
        }
    }

    // MARK: Sending

    /// The Quick Messages, above the message field: a tap sends one.
    @ViewBuilder
    private var quickMessages: some View {
        if !settings.messages.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(settings.messages.enumerated()), id: \.offset) { _, message in
                        Button(message) { sendText(message) }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// A message to say, with the keyboard's microphone, or type; it pages at once. A capsule with
    /// its send button inside, as in Messages.
    private var composer: some View {
        let canSend = !PagerText.clean(draft).isEmpty
        return HStack(spacing: 6) {
            TextField(replyingTo.map { "Reply to \(senderName($0))" }
                ?? (button.pagesEveryone ? "Message everyone" : "Message \(name)"), text: $draft)
                .focused($composing)
                .submitLabel(.send)
                .onSubmit(sendDraft)
                .padding(.leading, 16)
                .padding(.vertical, 11)
            Button(action: sendDraft) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(canSend ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(!canSend)
            .accessibilityLabel("Send")
            .padding(.trailing, 5)
        }
        .modifier(PagerComposerBackground())
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func sendDraft() {
        let text = PagerText.clean(draft)
        guard !text.isEmpty else { return }
        draft = ""
        sendText(text, replyingTo: replyingTo)
        replyingTo = nil
        // The keyboard stays up for the next one, as in Messages.
        composing = true
    }

    /// A message sent from here, until LF Hub's list has it.
    private struct Outgoing: Identifiable, Equatable {
        let id = UUID()
        let text: String
        /// Whom it pages: the chat's person or everyone, or the sender of the message it replies to.
        let target: String
        /// The message it replies to; nil for a page.
        let about: String?
        let at: Date
        var sent = false
        /// Why it did not go; nil while it is going, or once it went.
        var failure: String?
    }

    /// Pages with `text` and stays here; the message shows going out, then with how it went once LF
    /// Hub's list has it, or why it did not go.
    private func sendText(_ text: String, replyingTo answered: PagerMessage? = nil) {
        // A reply goes to the one who sent the message; in Everyone it stays in Everyone, beside the page.
        send(text, to: answered?.from ?? button.target, about: answered?.id)
    }

    // MARK: Tapbacks

    /// A page to this person, still open: theirs to mark done.
    private func canDone(_ message: PagerMessage, me: String?) -> Bool {
        message.isOpen && message.from != me && (message.to == nil || message.to == me)
    }

    /// A tapback, as Messages does it: the same one again takes it off.
    /// Fork: answers a question yes or no, 👍 or 👎, and it is done.
    private func answer(_ message: PagerMessage, with emoji: String) {
        guard !marking.contains(message.id) else { return }
        marking.insert(message.id)
        problem = nil
        Task { @MainActor in
            let answered = await inbox.answer(message.id, emoji: emoji)
            marking.remove(message.id)
            if answered {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                problem = "Answer not sent"
            }
        }
    }

    private func react(_ message: PagerMessage, with emoji: String) {
        let next = message.tapback(by: inbox.conversation?.me) == emoji ? nil : emoji
        problem = nil
        Task { @MainActor in
            if await inbox.react(message.id, emoji: next) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                problem = "Tapback not sent"
            }
        }
    }

    private func send(_ text: String, to target: String, about: String?) {
        let message = PagerText.clean(text)
        guard !message.isEmpty else { return }
        problem = nil
        let item = Outgoing(text: message, target: target, about: about, at: Date())
        outgoing.append(item)
        go(item)
    }

    private func go(_ item: Outgoing) {
        Task { @MainActor in
            let outcome = await PhonePager.shared.page(to: item.target, text: item.text, about: item.about,
                                                       minutes: item.about == nil ? settings.preset(for: item.text).minutes : nil)
            guard let index = outgoing.firstIndex(where: { $0.id == item.id }) else { return }
            switch outcome {
            case .sent:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                outgoing[index].sent = true
                // LF Hub's list has it by now; should it not, it goes from here all the same.
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                outgoing.removeAll { $0.id == item.id }
            case let .failed(why):
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                outgoing[index].failure = why
            }
        }
    }

    /// LF Hub's list has the message sent from here, which then shows from there.
    private func arrived(_ item: Outgoing) -> Bool {
        guard item.sent, let conversation = inbox.conversation else { return false }
        return conversation.messages.contains {
            $0.from == conversation.me && $0.text == item.text && $0.at >= item.at.addingTimeInterval(-60)
        }
    }

    /// Over the field while it replies to a message: whose and what, and ✕ to page instead.
    private func replyBanner(_ message: PagerMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Reply to \(senderName(message))")
                    .font(.caption.weight(.semibold))
                Text(message.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                replyingTo = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Don't reply")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .modifier(PagerComposerBackground())
        .padding(.horizontal)
    }

    /// A message going out, as a line of today: Sending…, Sent, or, for one that did not go, why, with a
    /// red ! to try again.
    private func outgoingRow(_ item: Outgoing) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if item.failure != nil {
                Button {
                    guard let index = outgoing.firstIndex(where: { $0.id == item.id }) else { return }
                    outgoing[index].failure = nil
                    go(outgoing[index])
                } label: {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Try Again")
            } else {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.blue)
                    .opacity(item.sent ? 1 : 0.5)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    if let failure = item.failure {
                        Text("Not Delivered: \(failure). Tap ! to try again.")
                            .foregroundStyle(.red)
                    } else {
                        Text(item.sent ? "Sent" : "Sending…")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption.weight(.medium))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// The pages and replies to this person that the chat shows and they have not read: LF Hub is
    /// told they read them, so their senders see it.
    private func markShownRead(_ conversation: PagerConversation?) {
        // Fork: LoopFollow runs on in the background, and a chat left open there is not being read.
        guard let conversation, UIApplication.shared.applicationState == .active,
              PagerOpenChat.target == button.target
        else { return }
        // Fork: on a Mac, only what came before its person last acted there (PagerPresence).
        let unread = conversation.chat(for: button).filter { $0.unseen(by: conversation.me) }.map(\.id)
            .filter { !HubClient.isMac || PagerPresence.shared.actedSince($0) }
        if !unread.isEmpty { inbox.markRead(unread, via: "chat") }
    }
}

/// Fork: the Pager message field's capsule: glass on iOS 26, a soft fill before.
/// Liquid Glass where iOS has it; a material before.
private struct PagerGlass<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

private struct PagerComposerBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(Capsule().fill(Color(.tertiarySystemFill)))
        }
    }
}

/// A button that reports when it is pressed and let go. Inside the carousel a press ends as soon as
/// a drag begins, so dragging a button moves the carousel instead of holding it.
private struct PhonePressReporting: ButtonStyle {
    let onPress: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        PressObserver(configuration: configuration, onPress: onPress)
    }

    private struct PressObserver: View {
        let configuration: ButtonStyleConfiguration
        let onPress: (Bool) -> Void

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .onChange(of: configuration.isPressed) { _, pressed in onPress(pressed) }
        }
    }
}
