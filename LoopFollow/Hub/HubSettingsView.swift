// LoopFollow
// HubSettingsView.swift

import SwiftUI

struct HubSettingsView: View {
    @ObservedObject private var hubURL = Storage.shared.hubURL
    @ObservedObject private var deviceKey = HubClient.shared.deviceKey
    @ObservedObject private var backgroundRefreshType = Storage.shared.backgroundRefreshType
    @ObservedObject private var laEnabled = Storage.shared.laEnabled
    @ObservedObject private var nightscoutURL = Storage.shared.url
    @ObservedObject private var dexcomUser = Storage.shared.shareUserName
    @ObservedObject private var role = HubClient.shared.role
    @ObservedObject private var joinedWithInvite = HubClient.shared.joinedWithInvite
    @ObservedObject private var hubInfo = HubClient.shared.hubInfo
    @ObservedObject private var hubConfirmed = HubClient.shared.hubConfirmed
    @ObservedObject private var hubProblems = HubClient.shared.hubProblems
    @ObservedObject private var unrecognizedByHub = HubClient.shared.unrecognizedByHub
    @ObservedObject private var lfKeyId = Storage.shared.lfKeyId
    @ObservedObject private var lfApnsKey = Storage.shared.lfApnsKey

    @State private var urlInput = Storage.shared.hubURL.value
    @State private var setupToken = ""
    @State private var patientName = ""
    @State private var deviceName = HubClient.defaultDeviceName // Fork: "Mac" on a Mac, not "iPad"
    /// The hub's devices offered when joining; nil until the address and token, or the
    /// invite, are checked.
    @State private var joinableDevices: [HubClient.Device]?
    /// The patient's name the hub gave with the devices offered when joining.
    @State private var joinPatientName: String?
    @State private var join = HubClient.Join.new
    /// A recently used device about to be replaced, with the question to ask first.
    @State private var replaceCandidate: ReplaceCandidate?
    /// The invite being joined with; nil while joining with the setup token.
    @State private var joinInvite: HubClient.Invite?
    @State private var inviteLink = ""
    @State private var inviteError: String?
    @State private var scanningInvite = false

    @State private var status: HubClient.Status?
    /// The newest LF Hub for the hub's channel; nil until known.
    @State private var latestHubVersion: String?
    @State private var statusError: String?
    @State private var devices: [HubClient.Device] = []
    /// Fork: the patient's Macs, by id, with who claimed each.
    @State private var macs: [UUID: HubClient.MacClaim] = [:]
    @State private var users: HubClient.Users? // Fork: users, each with their devices
    @State private var renaming: HubClient.User? // Fork
    @State private var newUserName = "" // Fork
    @State private var deviceToRename: HubClient.Device? // Fork: an admin renames a device
    @State private var newDeviceName = "" // Fork
    @State private var photoUser: HubClient.User? // Fork: a user's photo being chosen
    @State private var photosInfo: String? // Fork: how sending this device's photos went
    @State private var deviceToRemove: HubClient.Device?
    /// This phone, about to stop being an admin.
    @State private var deviceToDemote: HubClient.Device?
    @State private var sourceAction: SourceAction?
    @State private var shownInvite: ShownInvite?
    @State private var notifications: HubChecklist.Permission?
    @State private var confirmingDisconnect = false
    /// Just connected while another Background Refresh mode is chosen.
    @State private var offeringHubMode = false
    @State private var busy = false
    @State private var actionError: ActionError?
    @State private var testAlarmInfo: String?
    @State private var sourcesInfo: String?

    /// How often the page reads the hub's view again while it is shown.
    private static let reloadInterval: UInt64 = 30

    private enum SourceAction: Identifiable {
        case send, take
        var id: Self { self }
    }

    private struct ShownInvite: Identifiable {
        let invite: HubClient.Invite
        let expiresAt: Date
        var id: String { invite.code }
    }

    private struct ActionError: Identifiable {
        let title: String
        let message: String
        var id: String { title + message }
    }

    private struct ReplaceCandidate: Identifiable {
        let device: HubClient.Device
        let warning: String
        var id: UUID { device.id }
    }

    private var connected: Bool {
        !hubURL.value.isEmpty && !deviceKey.value.isEmpty
    }

    private var hubMode: Bool {
        backgroundRefreshType.value == .hub
    }

    private var isAdmin: Bool {
        connected && role.value == .admin
    }

    private func offers(_ feature: String) -> Bool {
        connected && hubInfo.value?.features.contains(feature) == true
    }

    var body: some View {
        sourceAndConnectionDialogs(deviceAlerts(form))
            .preferredColorScheme(Storage.shared.appearanceMode.value.colorScheme)
            .navigationTitle("LF Hub")
            .navigationBarTitleDisplayMode(.inline)
    }

    private var form: some View {
        Form {
            if !HubClient.canJoin { // Fork: a Mac joins too, for Pager
                Section { Text("LF Hub requires iOS 26 or later.").foregroundColor(.secondary) }
            } else if connected {
                connectedSections
            } else {
                connectSections
            }
        }
        .disabled(busy)
        .task {
            await readNotificationPermission()
            await refresh()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.reloadInterval * 1_000_000_000)
                if Task.isCancelled { break }
                await reload()
            }
        }
        .refreshable { await refresh() }
        .task(id: hubInfo.value) {
            guard let info = hubInfo.value else { return }
            latestHubVersion = await HubVersionManager.latestVersion(for: info)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task {
                await readNotificationPermission()
                await reload()
            }
        }
        // Fork: a device or user renamed, or a photo changed, anywhere: the lists follow at once.
        .onReceive(NotificationCenter.default.publisher(for: HubPeople.changed)) { _ in
            Task { await reload() }
        }
        .sheet(isPresented: $scanningInvite) {
            SimpleQRCodeScannerView { result in
                // The scanner can report a code more than once before it stops.
                guard scanningInvite else { return }
                scanningInvite = false
                if case let .success(text) = result {
                    inviteLink = text
                    readInvite(text)
                }
            }
        }
        .sheet(item: $shownInvite) { shown in
            HubInviteSheet(invite: shown.invite, expiresAt: shown.expiresAt, patientName: patientDisplayName)
        }
    }

    private func deviceAlerts(_ content: some View) -> some View {
        content
            .alert(actionError?.title ?? "", isPresented: Binding(get: { actionError != nil },
                                                                  set: { if !$0 { actionError = nil } }),
                   presenting: actionError)
            { _ in
                Button("OK", role: .cancel) {}
            } message: { error in
                Text(error.message)
            }
            .alert(replaceCandidate.map { "Replace \($0.device.name)?" } ?? "",
                   isPresented: Binding(get: { replaceCandidate != nil },
                                        set: { if !$0 { replaceCandidate = nil } }),
                   presenting: replaceCandidate)
            { candidate in
                Button("Cancel", role: .cancel) {}
                Button("Replace", role: .destructive) { choose(.replace(candidate.device.id), name: candidate.device.name) }
            } message: { candidate in
                Text(candidate.warning)
            }
            .alert(deviceToRemove.map { "Remove \($0.name)?" } ?? "",
                   isPresented: Binding(get: { deviceToRemove != nil },
                                        set: { if !$0 { deviceToRemove = nil } }),
                   presenting: deviceToRemove)
            { device in
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) { Task { await remove(device) } }
            } message: { _ in
                Text("The hub stops sending to it.")
            }
            .alert("Make this phone a member?",
                   isPresented: Binding(get: { deviceToDemote != nil },
                                        set: { if !$0 { deviceToDemote = nil } }),
                   presenting: deviceToDemote)
            { device in
                Button("Cancel", role: .cancel) {}
                Button("Make Member") { Task { await setRole(.member, of: device) } }
            } message: { _ in
                Text("This phone can no longer change the data source, invite or manage phones. Only another admin can make it an admin again.")
            }
            // Fork: rename a user.
            .alert("Rename User", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                   presenting: renaming)
            { user in
                TextField("Name", text: $newUserName)
                    .textInputAutocapitalization(.words)
                Button("Save") { Task { await rename(user, to: newUserName) } }
                Button("Use the Phone's Name") { Task { await rename(user, to: "") } }
                Button("Cancel", role: .cancel) {}
            } message: { user in
                Text("Pages, replies and Pager show \(user.me ? "your" : "this") name on every device. At most \(HubClient.userNameLimit) characters.")
            }
            // Fork: an admin renames a device; every device shows the new name.
            .alert("Rename Device", isPresented: Binding(get: { deviceToRename != nil }, set: { if !$0 { deviceToRename = nil } }),
                   presenting: deviceToRename)
            { device in
                TextField("Name", text: $newDeviceName)
                    .textInputAutocapitalization(.words)
                Button("Save") { Task { await renameDevice(device, to: newDeviceName) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Every device on LF Hub shows the new name at once. A person without a name of their own goes by their phone's.")
            }
            // Fork: a user's photo, for every device of the hub.
            .sheet(item: $photoUser) { user in
                HubUserPhotoEditor(user: user) { Task { await reload() } }
            }
    }

    private func sourceAndConnectionDialogs(_ content: some View) -> some View {
        let title: String = sourceAction == .take
            ? "Use the hub's data sources in this app?"
            : "Send this app's data sources to the hub?"
        return content
            .confirmationDialog(title,
                                isPresented: Binding(get: { sourceAction != nil },
                                                     set: { if !$0 { sourceAction = nil } }),
                                titleVisibility: .visible,
                                presenting: sourceAction)
            { action in
                Button(action == .take ? "Use Hub's Sources" : "Send to Hub") {
                    Task {
                        if action == .take { await takeSources() } else { await sendSources() }
                    }
                }
            } message: { action in
                Text(action == .take ? "This app's Nightscout and Dexcom settings are replaced."
                    : "The hub's Nightscout and Dexcom settings are replaced for every phone.")
            }
            .alert("Use LF Hub for Background Refresh?", isPresented: $offeringHubMode) {
                Button("Not Now", role: .cancel) {}
                Button("Use LF Hub") {
                    Task {
                        await BackgroundRefreshSettingsViewModel.change(to: .hub)?.value
                        await reload()
                    }
                }
            } message: {
                Text("The hub keeps the badge, Live Activity and alarms up to date while LoopFollow is closed. You can change this under Background Refresh.")
            }
            .confirmationDialog("Disconnect from LF Hub?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { Task { await disconnect() } }
            } message: {
                Text("This phone stops getting LF Hub's alarms. LoopFollow goes back to alarming by itself.")
            }
    }

    // MARK: - Not connected

    @ViewBuilder
    private var connectSections: some View {
        if let joinInvite, let joinableDevices {
            Section(header: Text("Join with Invite")) {
                row("Hub", Self.host(joinInvite))
                if let joinPatientName { row("Patient", joinPatientName) }
                Button("Use a Different Invite") { leaveInvite() }
            }
            joinChoiceSections(joinableDevices, invite: joinInvite)
        } else {
            Section(
                header: Text("Join with Invite"),
                footer: Text("Someone who manages LF Hub shows the invite under Settings → LF Hub → Invite Family Member.")
            ) {
                Button {
                    inviteError = nil
                    scanningInvite = true
                } label: {
                    Label("Scan Invite Code", systemImage: "qrcode.viewfinder")
                }
                TextField("Or paste the invite link", text: $inviteLink)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { readInvite(inviteLink) }
                    .onChange(of: inviteLink) { old, new in
                        if new.isEmpty { inviteError = nil }
                        if let invite = HubClient.Invite.pasted(from: old, to: new) { readInvite(invite.link) }
                    }
                Button("Continue") { readInvite(inviteLink) }
                    .disabled(inviteLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let inviteError {
                    Text(inviteError).font(.caption).foregroundColor(.red)
                }
            }

            Section(
                header: Text("Set Up as Owner"),
                footer: Text("The owner connects with the hub's setup token. The hub stores this phone's APN key, encrypted, to send it notifications.")
            ) {
                TextField("https://hub.example.com", text: $urlInput)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: urlInput) { joinableDevices = nil }
                TogglableSecureInput(placeholder: "Setup token", text: $setupToken, style: .singleLine)
                    .onChange(of: setupToken) { joinableDevices = nil }
                if joinableDevices == nil {
                    Button("Continue") { Task { await listDevices() } }
                        .disabled(urlInput.isEmpty || setupToken.isEmpty)
                } else if let joinPatientName {
                    row("Patient", joinPatientName)
                }
            }

            if let joinableDevices {
                joinChoiceSections(joinableDevices, invite: nil)
            }
        }
    }

    /// How this phone joins: a new hub creates the patient; otherwise it replaces a phone,
    /// copies one or comes as a new device. An invite cannot replace an admin's phone.
    @ViewBuilder
    private func joinChoiceSections(_ devices: [HubClient.Device], invite: HubClient.Invite?) -> some View {
        if devices.isEmpty {
            Section {
                if invite == nil { TextField("Patient name", text: $patientName) }
                TextField("This device's name", text: $deviceName)
                Button(invite.map { "Join \(Self.host($0))" } ?? "Connect") { Task { await connect() } }
            } footer: {
                if invite == nil { Text("A new hub: connecting creates the patient.") }
            }
        } else {
            let replaceable: [HubClient.Device] = HubClient.isMac ? [] : invite == nil ? devices : devices.filter { $0.role != .admin } // Fork: a Mac replaces no device
            Section(
                header: Text(HubClient.isMac ? "This Mac" : "This Phone"), // Fork
                footer: Text(HubClient.isMac ? "Copy another device's alarms to this Mac, or join as a new device." // Fork
                    : "Replace a phone you no longer use, or copy another phone's alarms to this one.")
            ) {
                ForEach(replaceable) { device in
                    joinRow("Replace \(device.name)", detail: deviceDetail(device), .replace(device.id),
                            name: device.name)
                    {
                        if let warning = HubClient.recentUseWarning(device, now: Date()) {
                            replaceCandidate = ReplaceCandidate(device: device, warning: warning)
                        } else {
                            choose(.replace(device.id), name: device.name)
                        }
                    }
                }
                ForEach(devices) { device in
                    joinRow("Copy Settings from \(device.name)", detail: nil, .copy(device.id),
                            name: HubClient.defaultDeviceName) // Fork: "Mac" on a Mac, not "iPad"
                }
                joinRow("New Device", detail: nil, .new, name: HubClient.defaultDeviceName) // Fork: "Mac" on a Mac, not "iPad"
            }
            Section {
                TextField("This device's name", text: $deviceName)
                Button(invite.map { "Join \(Self.host($0))" } ?? "Connect") { Task { await connect() } }
            }
        }
    }

    static func host(_ invite: HubClient.Invite) -> String {
        URL(string: invite.hubURL)?.host ?? invite.hubURL
    }

    private func choose(_ choice: HubClient.Join, name: String) {
        join = choice
        deviceName = name
    }

    private func joinRow(_ title: String, detail: String?, _ choice: HubClient.Join, name: String,
                         onSelect: (() -> Void)? = nil) -> some View
    {
        Button {
            if let onSelect { onSelect() } else { choose(choice, name: name) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundColor(.primary)
                    if let detail {
                        Text(detail).font(.caption).foregroundColor(.secondary)
                    }
                }
                Spacer()
                if join == choice {
                    Image(systemName: "checkmark").foregroundColor(.accentColor)
                }
            }
        }
    }

    // MARK: - Connected

    @ViewBuilder
    private var connectedSections: some View {
        if unrecognizedByHub.value {
            Section {
                Label("LF Hub doesn't recognize this phone", systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text("Another phone may have replaced it, an admin may have removed it, or the address may lead to a different server. LoopFollow alarms by itself and keeps trying. If this phone was replaced or removed, disconnect and join again with an invite.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                Button("Disconnect", role: .destructive) { confirmingDisconnect = true }
            }
        }

        if HubClient.isMac { macSection } // Fork: this Mac, and who claimed it

        Section(header: Text("Hub")) {
            row("Address", hubURL.value)
            if let info = hubInfo.value {
                row("LF Hub version", info.channel.map { "\(info.version) (\($0))" } ?? info.version,
                    color: latestHubVersion.map { HubVersionManager.isOutdated(info, latest: $0) ? .orange : .green } ?? .secondary)
                row("Latest LF Hub version", latestHubVersion ?? "Fetching…")
            }
            if let status {
                row("Patient", status.patient.name)
                row("This device", status.device.name)
                if offers("roles") {
                    row("Role", isAdmin ? "Admin" : "Member")
                }
                row("Live connection", status.live.connected ? "Connected" : "Disconnected")
                if let at = status.live.lastReadingAt {
                    row("Last reading", relative(at))
                }
                row("Push", status.device.apnsConfigured ? (status.device.apnsEnvironment ?? "") : "Not registered")
                if let at = status.device.lastPushAt {
                    row("Last push", "\(relative(at)) · \(status.device.lastPushStatus ?? "")")
                }
                if let alarm = status.device.activeAlarm {
                    row("Sounding alarm", "\(alarm.title) · \(relative(alarm.firedAt))")
                }
                if hubMode, !HubClient.isMac { // Fork: a Mac has no Live Activity.
                    let la = status.device.liveActivity
                    row("Live Activity", la.registered ? "Registered" : "No activity")
                    row("Push-to-start", la.pushToStartRegistered ? "Registered" : "Missing")
                    if let renewBy = la.renewBy {
                        row("Renews", la.renewalFailed ? "Failed, retrying" : relative(renewBy))
                    }
                    if let at = la.lastPushAt {
                        row("Last LA push", "\(relative(at)) · \(la.lastPushStatus ?? "")")
                    }
                }
            }
        }

        Section {
            let items = checklist
            if items.isEmpty {
                ProgressView()
            } else {
                HubChecklistRows(items: items) { fix in Task { await apply(fix) } }
            }
        } header: {
            Text("Ready")
        } footer: {
            if hubMode {
                Text("The hub sends the alarms, badge and Live Activity, so LoopFollow can stay closed. Alarms depend on the network and Apple's push service. If the hub stops working, LoopFollow alarms by itself only when iOS lets it run, which can take a long time while the phone is locked.")
            }
        }

        Section(
            header: Text("Patient Data Sources"),
            footer: Text(sourcesFooter)
        ) {
            if let status {
                if isAdmin, offers("sourceRevision") {
                    NavigationLink(value: SettingsRoute.nightscout) {
                        row("Nightscout", status.patient.nightscoutHost ?? "Not set")
                    }
                    NavigationLink(value: SettingsRoute.dexcom) {
                        row("Dexcom", status.patient.dexcom == true ? "Set" : "Not set")
                    }
                } else {
                    row("Nightscout", status.patient.nightscoutHost ?? "Not set")
                    row("Dexcom", status.patient.dexcom == true ? "Set" : "Not set")
                }
            }
            if !offers("sourceRevision") {
                if !joinedWithInvite.value {
                    Button("Send This App's Sources to the Hub") { sourceAction = .send }
                        .disabled(nightscoutURL.value.isEmpty && dexcomUser.value.isEmpty)
                }
                Button("Use the Hub's Sources in This App") { sourceAction = .take }
                    .disabled(status.map { $0.patient.nightscoutHost == nil && $0.patient.dexcom != true } ?? true)
            }
            if let sourcesInfo {
                Text(sourcesInfo).font(.footnote).foregroundColor(.secondary)
            }
        }

        if isAdmin, offers("invites") {
            Section(footer: Text("An invite lets one more phone follow \(patientDisplayName) as a member.")) {
                Button {
                    Task { await createInvite() }
                } label: {
                    Label("Invite Family Member", systemImage: "person.badge.plus")
                }
            }
        }

        if let users { // Fork: users, each with their devices
            usersSections(users)
        } else if !devices.isEmpty {
            Section {
                ForEach(devices) { device in
                    deviceEntry(device)
                }
            } header: {
                Text("Devices")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if isAdmin { Text("Tap a phone to remove it or change its role.") }
                    if !macs.isEmpty, !HubClient.isMac { // Fork
                        Text("Tap a Mac to claim it as yours: it then pages as you, and shows the pages that come to you.")
                    }
                }
            }
        }

        Section(header: Text("Hub Mode")) {
            row("Background Refresh", backgroundRefreshType.value.rawValue)
            Button("Send Test Alarm") { Task { await testAlarm() } }
            Button("Send Test Alarm in 30 s") { Task { await testAlarm(delaySeconds: 30) } }
            if let testAlarmInfo {
                Text(testAlarmInfo).font(.footnote).foregroundColor(.secondary)
            }
        }

        Section {
            Button("Disconnect", role: .destructive) { confirmingDisconnect = true }
        }
    }

    private var patientDisplayName: String {
        status?.patient.name ?? HubClient.shared.patientName.value
    }

    private var sourcesFooter: String {
        guard offers("sourceRevision") else {
            return "The hub reads Dexcom if set, otherwise Nightscout. Every phone keeps a copy for when LoopFollow reads the data itself."
        }
        return (isAdmin
            ? "A change made here reaches every phone following \(patientDisplayName)."
            : "An admin manages \(patientDisplayName)'s data sources.")
            + " The hub reads Dexcom if set, otherwise Nightscout. Every phone keeps a copy for when LoopFollow reads the data itself."
    }

    /// The checklist for the hub's last answer.
    private var checklist: [HubChecklist.Item] {
        var facts = HubChecklist.Facts()
        facts.hubMode = hubMode
        facts.hubLooksHealthy = HubWatchdog.hubLooksHealthy
        facts.notifications = notifications
        facts.alarmKit = HubChecklist.alarmKitPermission
        facts.liveActivityOn = laEnabled.value
        facts.ownApnKey = !lfKeyId.value.isEmpty && !lfApnsKey.value.isEmpty && !joinedWithInvite.value
        facts.ownKeyAllowed = !joinedWithInvite.value
        facts.isAdmin = isAdmin
        facts.hubSharesKeys = offers("sharedApnsKey")
        facts.sourcesDiffer = HubSourceSync.shared.isActive && HubSourceSync.shared.differsFromHub
        facts.drivesAlarms = HubClient.shared.drivesAlarms
        facts.hubProblems = hubProblems.value
        return HubChecklist.items(status: status, error: statusError, facts: facts, now: Date())
    }

    /// A device of the patient; an admin taps it, or swipes it, for its role and removal, and a phone
    /// taps a Mac to claim it (Fork).
    @ViewBuilder
    private func deviceEntry(_ device: HubClient.Device, kind: String? = nil, grouped: Bool = false) -> some View {
        let claimable = macs[device.id] != nil && !HubClient.isMac // Fork
        if claimable || (isAdmin && (offers("deviceNames") || device.current != true || (offers("roles") && device.role != nil))) { // Fork: rename
            Menu {
                deviceActions(device)
            } label: {
                deviceRow(device, kind: kind, grouped: grouped).contentShape(Rectangle())
            }
            .swipeActions { deviceActions(device) }
        } else {
            deviceRow(device, kind: kind, grouped: grouped)
        }
    }

    @ViewBuilder
    private func deviceActions(_ device: HubClient.Device) -> some View {
        if let mac = macs[device.id], !HubClient.isMac { macActions(device, mac) } // Fork
        if isAdmin, offers("deviceNames") { // Fork: an admin renames any device
            Button("Rename…") {
                newDeviceName = device.name
                deviceToRename = device
            }
            .tint(.gray)
        }
        if isAdmin {
            if offers("roles"), let role = device.role {
                Button(role == .admin ? "Make Member" : "Make Admin") {
                    if device.current == true, role == .admin {
                        deviceToDemote = device
                    } else {
                        Task { await setRole(role == .admin ? .member : .admin, of: device) }
                    }
                }
                .tint(.blue)
            }
            if device.current != true {
                Button("Remove", role: .destructive) { deviceToRemove = device }
            }
        }
    }

    /// Fork: `kind` ("phone", "watch" or "mac") shows its icon; `grouped`, under its user, leaves out
    /// a Mac's claim, which the user above says.
    private func deviceRow(_ device: HubClient.Device, kind: String? = nil, grouped: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                if let icon = deviceIcon(device, kind: kind) { // Fork
                    Image(systemName: icon).foregroundColor(.secondary).frame(width: 22)
                }
                Text(device.name).foregroundColor(.primary)
                if device.current == true {
                    Text("This device").font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                if !grouped, let mac = macs[device.id] { claimBadge(mac) } // Fork
                if device.pushFailingSince != nil {
                    Label("Push failing", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            }
            Text(deviceDetail(device)).font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: Fork: Macs

    /// This phone's id on the hub: the person a Mac it claims is for.
    private var myDeviceID: UUID? {
        devices.first(where: { $0.current == true })?.id
    }

    /// On a Mac: whether someone claimed it, and how, until then.
    @ViewBuilder
    private var macSection: some View {
        Section(
            header: Text("This Mac"),
            footer: Text("In Hub mode, LF Hub sends this Mac's alarms as notifications, even with LoopFollow closed, while the Mac is awake. A Mac has no critical alerts, so Do Not Disturb or a Focus can quiet them.")
        ) {
            if let id = myDeviceID, let claim = macs[id] {
                if claim.claimedBy == id { // For testing: a user of its own
                    Label("Test user: \(claim.claimedByName ?? "Test")", systemImage: "testtube.2")
                        .foregroundColor(.purple)
                } else if let name = claim.claimedByName {
                    Label("Claimed by \(name)", systemImage: "checkmark.seal.fill")
                        .foregroundColor(.green)
                } else {
                    Label("Unclaimed", systemImage: "questionmark.circle")
                        .foregroundColor(.orange)
                    Text("On your iPhone, open Settings → LF Hub, and tap this Mac under Other Devices to claim it. Until then, Pager on this Mac pages no one.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            } else {
                Text("Checking…").foregroundColor(.secondary)
            }
            // For testing: this Mac as a user of its own, to page an iPhone and back.
            if let id = myDeviceID, let claim = macs[id] {
                if claim.claimedBy == id {
                    Button("Stop Being a Test User", role: .destructive) {
                        Task { await setOwnUser(id, false) }
                    }
                } else {
                    Button("Use as a Test User") {
                        Task { await setOwnUser(id, true) }
                    }
                }
                Text("For testing: Use as a Test User makes this Mac a user of its own, named Test until renamed under Users, so it can page your iPhone and get pages from it. Stop gives it back unclaimed; claim it again from your iPhone.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
    }

    /// For testing: makes this Mac a user of its own, or stops it being one.
    private func setOwnUser(_ id: UUID, _ on: Bool) async {
        await run(on ? "Couldn't Make a Test User" : "Couldn't Stop the Test User") {
            if on {
                try await HubClient.shared.makeMacOwnUser(id)
            } else {
                try await HubClient.shared.releaseMac(id)
            }
        }
        await reload()
    }

    /// "Claimed by Dad" or "Unclaimed", beside a Mac in the device list.
    private func claimBadge(_ mac: HubClient.MacClaim) -> some View {
        let claimed = mac.claimedBy != nil
        return Text(claimed ? mac.claimedByName.map { "Claimed by \($0)" } ?? "Claimed" : "Unclaimed")
            .font(.caption.weight(.semibold))
            .foregroundColor(claimed ? .green : .orange)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill((claimed ? Color.green : Color.orange).opacity(0.15)))
    }

    /// Claim an unclaimed Mac; release one this phone's person claimed, or, as an admin, any.
    @ViewBuilder
    private func macActions(_ device: HubClient.Device, _ mac: HubClient.MacClaim) -> some View {
        if mac.claimedBy == nil {
            Button("Claim as My Mac") { Task { await claim(device) } }
                .tint(.green)
        } else if mac.claimedBy == myDeviceID || isAdmin {
            Button("Release Claim", role: .destructive) { Task { await release(device) } }
        }
    }

    private func claim(_ device: HubClient.Device) async {
        await run("Couldn't Claim the Mac") { try await HubClient.shared.claimMac(device.id) }
        await reload()
    }

    private func release(_ device: HubClient.Device) async {
        await run("Couldn't Release the Mac") { try await HubClient.shared.releaseMac(device.id) }
        await reload()
    }

    // MARK: Fork: users

    /// This device's user first, then the others as the hub lists them.
    private func orderedUsers(_ list: HubClient.Users) -> [HubClient.User] {
        list.users.filter(\.me) + list.users.filter { !$0.me }
    }

    /// A section for each user: their name, then their devices; then the devices no user has.
    @ViewBuilder
    private func usersSections(_ list: HubClient.Users) -> some View {
        let byID = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = orderedUsers(list)
        ForEach(ordered) { user in
            Section {
                userRow(user)
                ForEach(user.devices) { entry in
                    if let device = byID[entry.id] {
                        deviceEntry(device, kind: entry.kind, grouped: true)
                    }
                }
            } header: {
                if user.id == ordered.first?.id { Text("Users") }
            } footer: {
                if user.id == ordered.last?.id { Text(usersFooter) }
            }
        }
        // The pictures this device shows, sent to LF Hub for every device: for the first load.
        if list.users.contains(where: { $0.me || isAdmin }) {
            Section {
                Button {
                    Task { await sendPhotos(list) }
                } label: {
                    Label("Send This Device's Photos to LF Hub", systemImage: "arrow.up.circle")
                }
                .disabled(busy)
                if let photosInfo {
                    Text(photosInfo).font(.footnote).foregroundColor(.secondary)
                }
            } footer: {
                Text(isAdmin
                    ? "Sends the picture this device shows for each user, photo or emoji, to LF Hub, so every device of the hub shows it."
                    : "Sends the picture this device shows for you, photo or emoji, to LF Hub, so every device of the hub shows it.")
            }
        }
        let kinds = Dictionary(list.others.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        let others = devices.filter { kinds[$0.id] != nil }
        if !others.isEmpty {
            Section {
                ForEach(others) { device in
                    deviceEntry(device, kind: kinds[device.id])
                }
            } header: {
                Text("Other Devices")
            } footer: {
                Text(HubClient.isMac
                    ? "A watch no iPhone has linked, or a Mac no one has claimed."
                    : "A watch no iPhone has linked, or a Mac no one has claimed. Tap a Mac to claim it as yours: it then pages as you, and shows the pages that come to you.")
            }
        }
    }

    private var usersFooter: String {
        let rename = isAdmin ? "Tap a name to rename anyone." : "Tap your name to rename yourself."
        let devices = isAdmin ? " Tap a device to change its role or remove it." : ""
        return "Each person's name shows everywhere on Pager: pages, replies, ✅ Done and the Pager buttons. \(rename)\(devices)"
    }

    /// The user's photo and name, large, with "You" for this device's user; theirs or an admin's to
    /// rename and give a photo.
    @ViewBuilder
    private func userRow(_ user: HubClient.User) -> some View {
        let canRename = user.me || isAdmin
        let label = HStack(spacing: 12) {
            SenderAvatarView(name: user.name, size: 34)
            Text(user.name)
                .font(.headline)
                .foregroundColor(.primary)
            if user.me {
                Text("You").font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            if canRename {
                Image(systemName: "pencil").foregroundColor(.secondary)
            }
        }
        if canRename {
            Menu {
                Button {
                    photoUser = user
                } label: {
                    Label(user.photo == nil ? "Choose Photo…" : "Change Photo…", systemImage: "person.crop.circle")
                }
                Button {
                    newUserName = user.name
                    renaming = user
                } label: {
                    Label("Rename…", systemImage: "pencil")
                }
            } label: {
                label.contentShape(Rectangle())
            }
            .accessibilityHint("Photo and name of \(user.name)")
        } else {
            label
        }
    }

    private func deviceIcon(_ device: HubClient.Device, kind: String?) -> String? {
        switch kind {
        case "phone": return "iphone"
        case "watch": return "applewatch"
        case "mac": return "laptopcomputer"
        default: return macs[device.id] != nil ? "laptopcomputer" : nil
        }
    }

    /// Sends LF Hub the picture this device shows for each user it may give a photo: this device's
    /// user, or anyone, for an admin.
    private func sendPhotos(_ list: HubClient.Users) async {
        var sent: [String] = []
        photosInfo = nil
        await run("Couldn't Send Photos") {
            for user in list.users where user.me || isAdmin {
                guard let image = HubPhotoSource.image(for: user), let jpeg = SenderAvatarStore.hubJPEG(image) else { continue }
                try await HubClient.shared.setUserPhoto(user.id, jpeg: jpeg)
                SenderAvatarStore.shared.setHubPhoto(jpeg, version: Date().timeIntervalSince1970, for: [user.name])
                sent.append(user.name)
            }
        }
        photosInfo = sent.isEmpty ? "This device shows no picture to send." : "Sent to LF Hub: " + sent.joined(separator: ", ") + "."
        await reload()
    }

    private func rename(_ user: HubClient.User, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= HubClient.userNameLimit else {
            actionError = ActionError(title: "Name Too Long", message: "A name has at most \(HubClient.userNameLimit) characters.")
            return
        }
        await run("Couldn't Rename \(user.name)") { try await HubClient.shared.renameUser(user.id, to: trimmed) }
        await reload()
    }

    /// Fork: an admin renames a device, at most 64 characters; LF Hub tells every open app.
    private func renameDevice(_ device: HubClient.Device, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != device.name else { return }
        guard trimmed.count <= 64 else {
            actionError = ActionError(title: "Name Too Long", message: "A device's name has at most 64 characters.")
            return
        }
        await run("Couldn't Rename \(device.name)") { try await HubClient.shared.renameDevice(device.id, to: trimmed) }
        await reload()
    }

    /// Whether the device is an admin, when it was last used, and its app version.
    private func deviceDetail(_ device: HubClient.Device) -> String {
        var parts = [device.lastSeenAt.map { "Last used \(relative($0))" } ?? "Never used"]
        if device.role == .admin { parts.insert("Admin", at: 0) }
        if let version = device.appVersion { parts.append(version) }
        return parts.joined(separator: " · ")
    }

    private func row(_ title: String, _ value: String, color: Color = .secondary) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundColor(color).multilineTextAlignment(.trailing)
        }
    }

    private func relative(_ date: Date) -> String {
        Self.relative(date, now: Date())
    }

    /// A time relative to now; within a minute of now in words.
    static func relative(_ date: Date, now: Date) -> String {
        let interval = date.timeIntervalSince(now)
        if abs(interval) < 60 { return interval > 0 ? "in under a minute" : "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
    }

    // MARK: - Actions

    /// Runs an action the user started; a failure shows in an alert with `failureTitle`,
    /// in plain words, and goes to the log as the hub said it.
    private func run(_ failureTitle: String, _ action: () async throws -> Void) async {
        busy = true
        do {
            try await action()
        } catch {
            LogManager.shared.log(category: .hub, message: "\(failureTitle): \(error.localizedDescription)")
            actionError = ActionError(title: failureTitle, message: HubClient.userMessage(for: error))
        }
        busy = false
    }

    /// Brings the hub up to date, then reads its view of this device and the patient's devices.
    private func refresh() async {
        guard connected else { return }
        await HubClient.shared.sync()
        await reload()
    }

    /// Reads the hub's view of this device and the patient's devices again, without
    /// sending anything. A hub that does not answer shows on the Ready list.
    private func reload() async {
        guard connected else { return }
        do {
            status = try await HubClient.shared.currentStatus()
            statusError = nil
        } catch {
            if HubClient.isCancellation(error) { return }
            guard connected else {
                status = nil
                statusError = nil
                devices = []
                return
            }
            LogManager.shared.log(category: .hub, message: "Hub status failed: \(error.localizedDescription)")
            statusError = HubClient.userMessage(for: error)
            return
        }
        guard offers("devices") else {
            devices = []
            return
        }
        do {
            devices = try await HubClient.shared.devices()
        } catch {
            LogManager.shared.log(category: .hub, message: "Hub device list failed: \(error.localizedDescription)")
        }
        // Fork: the Macs, and who claimed each; a hub without them has none.
        macs = (try? await HubClient.shared.macClaims()) ?? [:]
        // Fork: the users, each with their devices; Pager's buttons follow their names.
        if offers("users"), let list = try? await HubClient.shared.users() {
            users = list
            await HubPeople.apply(list)
        } else {
            users = nil
        }
    }

    private func readNotificationPermission() async {
        notifications = await HubChecklist.notificationPermission()
        await HubClient.shared.readNotificationPermission()
    }

    private func listDevices() async {
        await run("Could Not Reach LF Hub") {
            let list = try await HubClient.shared.joinableDevices(url: urlInput, setupToken: setupToken)
            joinInvite = nil
            join = .new
            deviceName = HubClient.defaultDeviceName // Fork: "Mac" on a Mac, not "iPad"
            joinPatientName = list.patientName
            joinableDevices = list.devices
        }
    }

    /// Reads a scanned, pasted or submitted invite and offers the hub's devices to join as.
    private func readInvite(_ text: String) {
        guard let invite = HubClient.Invite(link: text) else {
            inviteError = "This is not an LF Hub invite link."
            return
        }
        guard invite != joinInvite, !busy else { return }
        inviteError = nil
        Task {
            busy = true
            defer { busy = false }
            do {
                let list = try await HubClient.shared.joinableDevices(invite: invite)
                join = .new
                deviceName = HubClient.defaultDeviceName // Fork: "Mac" on a Mac, not "iPad"
                joinInvite = invite
                joinPatientName = list.patientName
                joinableDevices = list.devices
            } catch {
                LogManager.shared.log(category: .hub, message: "Invite not read: \(error.localizedDescription)")
                inviteError = HubClient.userMessage(for: error)
            }
        }
    }

    private func leaveInvite() {
        joinInvite = nil
        joinableDevices = nil
        joinPatientName = nil
        inviteLink = ""
        inviteError = nil
    }

    private func connect() async {
        await run("Could Not Join LF Hub") {
            defer {
                if connected {
                    setupToken = ""
                    joinableDevices = nil
                    joinPatientName = nil
                    joinInvite = nil
                    inviteLink = ""
                }
            }
            let choice = joinableDevices?.isEmpty == false ? join : .new
            if let joinInvite {
                try await HubClient.shared.join(invite: joinInvite, deviceName: deviceName, join: choice)
            } else {
                try await HubClient.shared.claim(url: urlInput, setupToken: setupToken, patientName: patientName,
                                                 deviceName: deviceName, join: choice)
            }
        }
        await reload()
        if connected, backgroundRefreshType.value != .hub { offeringHubMode = true }
    }

    private func sendSources() async {
        sourcesInfo = nil
        await run("Could Not Send the Data Sources") {
            try await HubSourceSync.shared.sendOwn()
            sourcesInfo = "Data sources sent to the hub."
            status = try await HubClient.shared.status()
        }
    }

    private func takeSources() async {
        sourcesInfo = nil
        await run("Could Not Use the Hub's Data Sources") {
            try await HubSourceSync.shared.takeHub()
            sourcesInfo = "This app now uses the hub's data sources."
        }
    }

    private func createInvite() async {
        await run("Could Not Create an Invite") {
            let (invite, expiresAt) = try await HubClient.shared.createInvite()
            shownInvite = ShownInvite(invite: invite, expiresAt: expiresAt)
        }
    }

    private func setRole(_ role: HubClient.Role, of device: HubClient.Device) async {
        await run("Could Not Change the Role") {
            try await HubClient.shared.setRole(role, of: device.id)
            LogManager.shared.log(category: .hub, message: "Device \(device.id.uuidString.prefix(8)) made \(role.rawValue)")
        }
        await reload()
    }

    private func remove(_ device: HubClient.Device) async {
        await run("Could Not Remove the Phone") {
            try await HubClient.shared.deleteDevice(device.id)
        }
        await reload()
    }

    private func testAlarm(delaySeconds: Int = 0) async {
        testAlarmInfo = nil
        await run("Could Not Send the Test Alarm") {
            try await HubClient.shared.sendTestAlarm(delaySeconds: delaySeconds)
            testAlarmInfo = delaySeconds > 0 ? "Test alarm in \(delaySeconds) s. Lock the phone now." : "Test alarm sent."
        }
    }

    /// Carries out a checklist item's fix, then reads the hub's view again.
    private func apply(_ fix: HubChecklist.Fix) async {
        await HubChecklist.perform(fix)
        await readNotificationPermission()
        await refresh()
    }

    private func disconnect() async {
        busy = true
        await HubClient.shared.disconnect()
        status = nil
        statusError = nil
        devices = []
        busy = false
    }
}

/// An invite's QR code for another phone to scan in LoopFollow, and its link to share.
struct HubInviteSheet: View {
    let invite: HubClient.Invite
    let expiresAt: Date
    let patientName: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    QRCodeDisplayView(qrCodeString: invite.link, size: CGSize(width: 260, height: 260))
                        .padding(.top, 8)
                    Text("On the other phone, open LoopFollow, go to Settings → LF Hub → Join with Invite, and scan this code.")
                        .multilineTextAlignment(.center)
                    Text("The invite works once, until \(expiresAt.formatted(date: .abbreviated, time: .shortened)). Share it only with someone who should follow \(patientName).")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    ShareLink(item: invite.link) {
                        Label("Share Invite Link", systemImage: "square.and.arrow.up")
                    }
                }
                .padding()
            }
            .navigationTitle("Invite Family Member")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Shown while LF Hub mode is selected and the hub does not drive the alarms:
/// the app alarms itself, and the LF Hub page lists what is missing.
struct HubModeWarning: View {
    @ObservedObject private var backgroundRefreshType = Storage.shared.backgroundRefreshType
    @ObservedObject private var hubConfirmed = HubClient.shared.hubConfirmed
    @ObservedObject private var hubProblems = HubClient.shared.hubProblems
    @ObservedObject private var notificationsAllowed = HubClient.shared.notificationsAllowed
    @ObservedObject private var looksHealthy = HubWatchdog.looksHealthy

    /// Hub mode is selected and the hub does not drive the alarms. The hub's health turns
    /// with time; views follow it through `HubWatchdog.looksHealthy`, set at each check.
    static var isShown: Bool {
        HubClient.isSupported && Storage.shared.backgroundRefreshType.value == .hub && !HubClient.shared.drivesAlarms
    }

    var body: some View {
        if Self.isShown {
            NavigationLink(value: SettingsRoute.hub) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("LF Hub is not sending this phone's alarms", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.red)
                    Text("LoopFollow checks the alarms itself until LF Hub is ready. See what is missing.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// A compact line on Home while LF Hub mode is selected and the hub does not drive the
/// alarms; tapping it opens the LF Hub page.
struct HubStatusBanner: View {
    let onTap: () -> Void

    @ObservedObject private var backgroundRefreshType = Storage.shared.backgroundRefreshType
    @ObservedObject private var hubConfirmed = HubClient.shared.hubConfirmed
    @ObservedObject private var hubProblems = HubClient.shared.hubProblems
    @ObservedObject private var notificationsAllowed = HubClient.shared.notificationsAllowed
    @ObservedObject private var looksHealthy = HubWatchdog.looksHealthy

    var body: some View {
        if HubModeWarning.isShown {
            Button(action: onTap) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("LF Hub isn't sending alarms. LoopFollow is alarming by itself.")
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .padding([.horizontal, .top], 8)
        }
    }
}

/// The LF Hub page on its own, as Home opens it from the banner.
struct HubSettingsSheet: View {
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            HubSettingsView()
                .navigationDestination(for: SettingsRoute.self) { $0.destination }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onDone)
                    }
                }
        }
    }
}
