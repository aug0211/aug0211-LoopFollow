// LoopFollow
// HubManagedSettings.swift

import SwiftUI

/// Data-source settings while LF Hub keeps the patient's data source the same on every
/// phone. A member sees them read only. An admin confirms once that a change reaches every
/// phone; the change then goes to the hub after the app's own check of it. While this
/// phone's settings are not the hub's, an admin can put the hub's back or try again.
struct HubManagedSources<Content: View>: View {
    /// Fork: what the screen's fields are, as "Dexcom account" or "Nightscout site", for the texts below.
    var shared: String? = nil
    @ViewBuilder let content: Content

    @ObservedObject private var deviceKey = HubClient.shared.deviceKey
    @ObservedObject private var role = HubClient.shared.role
    @ObservedObject private var hubInfo = HubClient.shared.hubInfo
    @ObservedObject private var patientName = HubClient.shared.patientName
    @ObservedObject private var sync = HubSourceSync.shared
    @ObservedObject private var url = Storage.shared.url
    @ObservedObject private var token = Storage.shared.token
    @ObservedObject private var dexcomUser = Storage.shared.shareUserName
    @ObservedObject private var dexcomPassword = Storage.shared.sharePassword
    @ObservedObject private var dexcomServer = Storage.shared.shareServer
    @State private var unlocked = false
    @State private var confirming = false

    private var patient: String {
        patientName.value.isEmpty ? "the patient" : patientName.value
    }

    var body: some View {
        if sync.isActive {
            Section {
                if HubClient.shared.isAdmin {
                    if unlocked {
                        changeStatus
                    } else if sync.differsFromHub {
                        notShared(sync.state.failure)
                    } else {
                        Text(shared.map { "Every device following \(patient) uses this \($0), through LF Hub." } // Fork
                            ?? "LF Hub shares this data source with every device following \(patient).")
                            .foregroundColor(.secondary)
                        Button(shared.map { "Edit \($0.capitalized)" } ?? "Change Data Source") { confirming = true } // Fork
                    }
                } else {
                    Label("Managed by LF Hub", systemImage: "lock.fill")
                    Text(shared.map { "An admin sets this \($0) for every device following \(patient)." } // Fork
                        ?? "An admin sets \(patient)'s data source for every device.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .alert(shared.map { "Edit the \($0)?" } ?? "Change the data source?", isPresented: $confirming) { // Fork
                Button("Cancel", role: .cancel) {}
                Button("Continue") {
                    sync.beginEditing()
                    unlocked = true
                }
            } message: {
                Text(shared.map { _ in "A change applies to every device following \(patient)." } // Fork
                    ?? "This changes the data source for everyone following \(patient).")
            }
            .onDisappear { if unlocked { sync.endEditing() } }
        }
        Group { content }
            .disabled(sync.isActive && !(HubClient.shared.isAdmin && unlocked))
    }

    @ViewBuilder
    private var changeStatus: some View {
        switch sync.state {
        case .idle:
            Text("Changes go to LF Hub once LoopFollow has checked them.")
                .font(.footnote)
                .foregroundColor(.secondary)
        case .checking:
            HStack {
                ProgressView()
                Text("Checking the data source…").foregroundColor(.secondary)
            }
        case .sent:
            Label("Sent to LF Hub", systemImage: "checkmark.circle.fill")
                .foregroundColor(.green)
        case let .failed(reason):
            notShared(reason)
        }
    }

    /// This phone's data source is not the one LF Hub shares: why, and the way back.
    @ViewBuilder
    private func notShared(_ reason: String?) -> some View {
        Label("Not shared with LF Hub", systemImage: "exclamationmark.triangle.fill")
            .foregroundColor(.orange)
        Text((reason.map { $0 + " " } ?? "")
            + "Until it is, this device's data source is not the one other devices use.")
            .font(.footnote)
            .foregroundColor(.secondary)
        Button("Undo") { Task { await sync.undo() } }
        Button("Try Again") { Task { await sync.retry() } }
    }
}

extension HubSourceSync.State {
    /// Why the last change did not reach the hub, if it did not.
    var failure: String? {
        if case let .failed(reason) = self { return reason }
        return nil
    }
}

/// The APN settings while LF Hub pushes to this phone with the APN key an admin added.
/// The key here stays this phone's own: remote control signs with it.
struct HubManagedApnKey<Content: View>: View {
    @ViewBuilder let content: Content

    @ObservedObject private var deviceKey = HubClient.shared.deviceKey
    @ObservedObject private var apnsKeyShared = HubClient.shared.apnsKeyShared

    private var shared: Bool {
        HubClient.shared.isConnected && apnsKeyShared.value
    }

    var body: some View {
        if shared {
            Section {
                Label("Shared by LF Hub", systemImage: "person.2.fill")
                Text("LF Hub notifies this device with the APN key an admin added. Remote Control needs a key here as well.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        content
    }
}
