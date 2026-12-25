// LoopFollow
// SensorSwapView.swift

// Fork-only: Remote > CGM Sensors for Trio. The screen says which Dexcom G6 transmitter Trio loops from
// and which is the secondary one before anything is sent, names both in the confirmation, and shows the
// sensors of Trio's reply at once. None of it is on the main screens. What it says is worked out in
// SensorSwapScreen.swift. TrioRemoteControlView.swift only calls in here.

import Combine
import Foundation
import SwiftUI
import UIKit

/// Fork: Remote > CGM Sensors for Trio.
struct SensorSwapView: View {
    @ObservedObject private var remote = SensorSwapRemote.shared
    @ObservedObject private var report = SensorSwapRemote.report
    @ObservedObject private var remoteCommands = Storage.shared.remoteCommands
    @ObservedObject private var remoteType = Storage.shared.remoteType
    @ObservedObject private var device = Storage.shared.device
    /// The swap the confirmation asks about. Kept when it closes, so its words stay while it does.
    @State private var offer: Offer?
    @State private var confirming = false
    @State private var authFailure: String?
    /// Moves on, so the status's age stays true while the screen is open.
    @State private var tick = Date()

    private struct Offer: Equatable {
        let target: String
        let active: String
    }

    var body: some View {
        List {
            if !SensorSwapRemote.isOffered(remoteType: remoteType.value, device: device.value, remoteCommands: remoteCommands.value) {
                Section {
                    Text("Trio does not list the sensor swap among the remote commands it accepts.")
                        .foregroundColor(.secondary)
                }
            } else if let shown = remote.shown(report.value) {
                let screen = SensorSwapScreen(shown, now: tick, glucose: SensorSwapText.glucose, time: { SensorSwapText.time($0, now: tick) })
                sensorsSection(screen)
                resultSection
                swapSection(screen)
            } else {
                Section {
                    Text("Not available. Trio's latest status names no Dexcom G6 sensor that Trio reads itself.")
                        .foregroundColor(.secondary)
                }
                resultSection
            }
        }
        .navigationBarTitle("CGM Sensors", displayMode: .inline)
        .alert(
            offer.map { SensorSwapText.confirmation(target: $0.target, active: $0.active) } ?? "",
            isPresented: $confirming
        ) {
            Button("Swap") {
                if let offer { authenticateAndSend(offer) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(SensorSwapText.pauseNote)
        }
        .alert("Not Sent", isPresented: Binding(get: { authFailure != nil }, set: { if !$0 { authFailure = nil } })) {
            Button("OK", role: .cancel) { authFailure = nil }
        } message: {
            Text(authFailure ?? "")
        }
        .onAppear {
            tick = Date()
            remote.screenAppeared()
        }
        .onDisappear { remote.dismissResult() }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { tick = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            tick = Date()
            remote.readDeliveredReplies()
        }
    }

    /// Always there before a swap is sent: the sensor Trio loops from, and the secondary one.
    private func sensorsSection(_ screen: SensorSwapScreen) -> some View {
        Section(header: Text("Sensors"), footer: Text(screen.sourceLine)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(screen.activeLine)
                if let since = screen.sinceLine {
                    Text(since)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            Text(screen.secondaryLine)
        }
    }

    @ViewBuilder
    private var resultSection: some View {
        if case let .finished(outcome) = remote.phase {
            Section(header: Text("Last Command")) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: outcome.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundColor(outcome.success ? .green : .red)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(outcome.headline)
                        if let detail = outcome.detail {
                            Text(detail)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func swapSection(_ screen: SensorSwapScreen) -> some View {
        Section(footer: swapFooter(screen)) {
            Button {
                guard let target = screen.target else { return }
                offer = Offer(target: target, active: screen.active)
                confirming = true
            } label: {
                HStack(spacing: 8) {
                    Text(screen.buttonTitle)
                    if remote.isSending {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(screen.target == nil || remote.isSending)
        }
    }

    private func swapFooter(_ screen: SensorSwapScreen) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if remote.isSending {
                Text("Sent, waiting for Trio.")
            } else if let note = screen.note {
                Text(note)
            }
            Text(SensorSwapText.pauseNote)
        }
    }

    private func authenticateAndSend(_ offer: Offer) {
        AuthService.authenticate(reason: "Loop from the sensor on transmitter \(offer.target)") { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    SensorSwapRemote.shared.send(transmitter: offer.target)
                case let .unavailable(message):
                    authFailure = message
                case .failed:
                    authFailure = "Authentication failed"
                case .canceled:
                    break
                }
            }
        }
    }
}

/// Fork: the Remote screen's way to the CGM Sensors screen. There when Trio lists swap_sensor among its
/// remote commands and its devicestatus names the sensors it reads: without those the swap is not available.
struct SensorSwapBar: View {
    @ObservedObject private var report = SensorSwapRemote.report
    @ObservedObject private var remoteCommands = Storage.shared.remoteCommands
    @ObservedObject private var remoteType = Storage.shared.remoteType
    @ObservedObject private var device = Storage.shared.device

    var body: some View {
        if report.value?.sensors != nil,
           SensorSwapRemote.isOffered(remoteType: remoteType.value, device: device.value, remoteCommands: remoteCommands.value)
        {
            CommandButtonView(
                command: "CGM Sensors",
                iconName: "arrow.left.arrow.right",
                destination: SensorSwapView(),
                color: RemoteCommandColor.profiles,
                compact: true
            )
            .padding(.horizontal)
        }
    }
}
