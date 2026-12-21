// LoopFollow
// SmoothingRemote.swift

// Fork-only: Trio's "Smooth Glucose" setting from Remote > Profiles (the set_smoothing command).
// Trio replies with the state after the command; the next devicestatus confirms it. TherapyProfilesView,
// TrioRemoteControlView, RemoteCommandTracker and SmoothedGlucose only call in here.

import Combine
import SwiftUI

/// Sends set_smoothing and follows it: the reply, then the next devicestatus.
final class SmoothingRemote: ObservableObject {
    static let shared = SmoothingRemote()
    private init() {}

    /// A devicestatus older than this says nothing about the current setting.
    static let freshFor: TimeInterval = 15 * 60
    /// How long a sent command waits for Trio's reply.
    static let replyTimeout: TimeInterval = 120
    /// How long a confirmed command waits for a devicestatus that shows it.
    static let confirmTimeout: TimeInterval = 10 * 60

    enum Phase: Equatable {
        case idle
        /// Sent; waiting for Trio's reply.
        case sending(target: Bool)
        /// Trio replied it is set; waiting for a devicestatus that shows it.
        case confirming(target: Bool, repliedAt: Date)
        case failed(message: String)
    }

    @Published private(set) var phase: Phase = .idle

    private var commandID: String?
    private var timeout: DispatchWorkItem?
    private var noted = false

    /// Offered when Trio Remote Control targets a Trio whose Nightscout profile lists "set_smoothing".
    static var isOffered: Bool {
        TrioMealTreatment.remoteControlActive(remoteType: Storage.shared.remoteType.value, device: Storage.shared.device.value)
            && Storage.shared.remoteCommands.value.contains(TRCCommandType.setSmoothing.rawValue)
    }

    /// Trio's setting as its latest devicestatus says, when that is at most 15 minutes old; nil otherwise.
    static func knownState(_ report: SmoothingReport?, now: Date = Date()) -> Bool? {
        guard let report, let on = report.smoothGlucose, let at = report.at,
              now.timeIntervalSince(at) <= freshFor, at.timeIntervalSince(now) <= 120
        else { return nil }
        return on
    }

    var isPending: Bool {
        switch phase {
        case .sending, .confirming: return true
        default: return false
        }
    }

    /// The setting the switch shows: the one asked for while pending, else the devicestatus's.
    func shownState(_ report: SmoothingReport?, now: Date = Date()) -> Bool? {
        switch phase {
        case let .sending(target), let .confirming(target, _): return target
        default: return Self.knownState(report, now: now)
        }
    }

    // MARK: Sending

    /// Sends the command; device authentication has passed. Main thread.
    func send(enabled: Bool) {
        let id = UUID().uuidString
        begin(enabled: enabled, commandID: id)
        LogManager.shared.log(category: .apns, message: "Sending set_smoothing enabled=\(enabled)")
        PushNotificationManager().sendSmoothingPushNotification(enabled: enabled, commandID: id) { success, error in
            DispatchQueue.main.async {
                guard self.commandID == id else { return }
                if !success { self.fail(error ?? "The command was not sent.") }
            }
        }
    }

    /// Waits for the reply to the command `commandID`, for at most two minutes.
    func begin(enabled: Bool, commandID id: String, now: Date = Date()) {
        commandID = id
        noted = false
        lateTarget = nil
        sentAt = now
        phase = .sending(target: enabled)
        arm(Self.replyTimeout) { [weak self] in
            self?.fail("No reply from Trio within 2 minutes. Trio's smoothing is as its latest status shows.", awaiting: enabled)
        }
    }

    /// A push from Trio: the reply to the command, matched by its command_id. Called for every reply.
    func noteReply(_ userInfo: [AnyHashable: Any]) {
        guard userInfo["command_type"] as? String == TRCCommandType.setSmoothing.rawValue,
              let id = userInfo["command_id"] as? String
        else { return }
        let status = userInfo["command_status"] as? String
        let smoothing = userInfo["smoothing"] as? Bool
        let body = ((userInfo["aps"] as? [String: Any])?["alert"] as? [String: Any])?["body"] as? String
        onMain {
            // The reply to the command waited for, or a late one to a command that got no reply in time.
            let target: Bool
            if case let .sending(sent) = self.phase {
                target = sent
            } else if case .failed = self.phase, let late = self.lateTarget {
                target = late
            } else {
                return
            }
            guard self.commandID == id else { return }
            LogManager.shared.log(category: .apns, message: "set_smoothing reply: status=\(status ?? "-") smoothing=\(smoothing.map { "\($0)" } ?? "-")")
            // A success without the state after it is taken as the state asked for.
            if status == "success", (smoothing ?? target) == target {
                self.writeNote(enabled: target)
                self.phase = .confirming(target: target, repliedAt: Date())
                self.arm(Self.confirmTimeout) { [weak self] in
                    guard let self, case .confirming = self.phase else { return }
                    self.phase = .idle
                }
                self.refreshDeviceStatus()
                self.check(SmoothedGlucose.report.value)
            } else if status == "success", let smoothing {
                self.fail("Trio replied that smoothing is \(smoothing ? "on" : "off").")
            } else {
                self.fail(body ?? "Trio did not change smoothing.")
            }
        }
    }

    /// A new devicestatus: confirms a pending command once it shows the setting asked for. Main thread.
    func check(_ report: SmoothingReport?) {
        switch phase {
        case let .sending(target):
            // The reply may not reach this device; a fresh status showing the change confirms it too.
            guard let at = report?.at, at > sentAt, Self.knownState(report) == target else { return }
            writeNote(enabled: target)
            finish()
        case let .confirming(target, repliedAt):
            guard let at = report?.at, at > repliedAt.addingTimeInterval(-60) else { return }
            if Self.knownState(report) == target {
                finish()
            } else if Self.knownState(report) == !target, at > repliedAt.addingTimeInterval(30) {
                fail("Trio replied that smoothing is \(target ? "on" : "off"), but its latest status says \(target ? "off" : "on").")
            }
        case .failed:
            // No reply in time, yet a later status shows the change: it went through.
            guard let target = lateTarget, let at = report?.at, at > sentAt, Self.knownState(report) == target else { return }
            writeNote(enabled: target)
            finish()
        default:
            break
        }
    }

    private var sentAt = Date.distantPast
    /// The setting a command asked for that got no reply in time, which a later status may still show.
    private var lateTarget: Bool?

    private func finish() {
        timeout?.cancel()
        timeout = nil
        commandID = nil
        lateTarget = nil
        phase = .idle
    }

    private func fail(_ message: String, awaiting target: Bool? = nil) {
        timeout?.cancel()
        timeout = nil
        if target == nil { commandID = nil } // a late reply to it may still come
        lateTarget = target
        phase = .failed(message: message)
        LogManager.shared.log(category: .apns, message: "set_smoothing failed: \(message)")
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    /// The reply timeout, now. For tests.
    func expireForTesting() {
        guard case let .sending(target) = phase else { return }
        fail("No reply from Trio within 2 minutes. Trio's smoothing is as its latest status shows.", awaiting: target)
    }

    func clearFailure() {
        if case .failed = phase { phase = .idle }
    }

    private func arm(_ seconds: TimeInterval, _ work: @escaping () -> Void) {
        timeout?.cancel()
        let item = DispatchWorkItem(block: work)
        timeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    /// Fetches the devicestatus soon, and again, until it shows the change.
    private func refreshDeviceStatus() {
        for delay in [15.0, 45.0, 90.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, case .confirming = self.phase else { return }
                TaskScheduler.shared.rescheduleTask(id: .deviceStatus, to: Date())
            }
        }
    }

    // MARK: Nightscout note

    /// "Smoothing turned on by Dad", once per command, like the other remote commands' notes.
    private func writeNote(enabled: Bool) {
        guard !noted else { return }
        noted = true
        let sender = Storage.shared.user.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = "Smoothing turned \(enabled ? "on" : "off")" + (sender.isEmpty ? "" : " by \(sender)")
        Task { await Self.upload(note: text, sender: sender) }
    }

    private static func upload(note: String, sender: String) async {
        guard Storage.shared.nsWriteAuth.value, !Storage.shared.url.value.isEmpty,
              let url = URL(string: Storage.shared.url.value + "/api/v1/treatments")
        else { return }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let body: [String: Any] = [
            "eventType": "Note",
            "enteredBy": "LoopFollow",
            "created_at": formatter.string(from: Date()),
            "notes": note,
            // Marks it as a remote command's note: LoopFollow keeps it off the graph, as the others.
            RemoteBolusAttribution.senderKey: sender.isEmpty ? RemoteBolusAttribution.thisDeviceName : sender,
            RemoteBolusAttribution.deviceKey: RemoteBolusAttribution.thisDeviceName,
            RemoteBolusAttribution.kindKey: "smoothing",
        ]
        do {
            let jwt = try await NightscoutUtils.retrieveJWTToken()
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(status) else {
                throw NightscoutUtils.NightscoutError.networkError
            }
        } catch {
            LogManager.shared.log(category: .nightscout, message: "Smoothing note upload failed: \(error.localizedDescription)")
        }
    }
}

/// Fork: the "Smooth Glucose" switch at the top of Remote > Profiles for Trio.
struct SmoothingToggleSection: View {
    @ObservedObject private var remote = SmoothingRemote.shared
    @ObservedObject private var report = SmoothedGlucose.report
    @ObservedObject private var remoteCommands = Storage.shared.remoteCommands
    @State private var asking: Bool?
    @State private var authFailure: String?
    /// Moves on, so a status that grows older than 15 minutes shows as unknown while the screen is open.
    @State private var tick = Date()

    static let onText = "Trio will dose from smoothed glucose, and smoothed glucose becomes the main value in Trio, Nightscout, "
        + "Dexcom Share and LoopFollow. The raw reading stays visible as a secondary value."
    static let offText = "Trio will dose from the raw CGM reading, and the raw reading becomes the main value in Trio, Nightscout, "
        + "Dexcom Share and LoopFollow again."

    var body: some View {
        if SmoothingRemote.isOffered, remoteCommands.value.contains(TRCCommandType.setSmoothing.rawValue) {
            let shown = remote.shownState(report.value, now: tick)
            Section(footer: footer(shown: shown)) {
                if let shown {
                    Toggle(isOn: Binding(get: { shown }, set: { asking = $0 })) {
                        HStack(spacing: 8) {
                            Text("Smooth Glucose")
                            if remote.isPending { ProgressView() }
                        }
                    }
                    .disabled(remote.isPending)
                } else {
                    HStack {
                        Text("Smooth Glucose")
                        Spacer()
                        Text("Unknown").foregroundColor(.secondary)
                    }
                    .foregroundColor(.secondary)
                }
            }
            .alert(asking == true ? "Turn Smoothing On?" : "Turn Smoothing Off?", isPresented: Binding(
                get: { asking != nil },
                set: { if !$0 { asking = nil } }
            )) {
                Button(asking == true ? "Turn On" : "Turn Off") {
                    if let enabled = asking { authenticateAndSend(enabled) }
                    asking = nil
                }
                Button("Cancel", role: .cancel) { asking = nil }
            } message: {
                Text(asking == true ? Self.onText : Self.offText)
            }
            .alert("Not Sent", isPresented: Binding(get: { authFailure != nil }, set: { if !$0 { authFailure = nil } })) {
                Button("OK", role: .cancel) { authFailure = nil }
            } message: {
                Text(authFailure ?? "")
            }
            .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { tick = $0 }
        }
    }

    @ViewBuilder
    private func footer(shown: Bool?) -> some View {
        switch remote.phase {
        case .sending:
            Text("Sent, waiting for Trio.")
        case .confirming:
            Text("Trio confirmed. Waiting for its next status to show it.")
        case let .failed(message):
            Text(message).foregroundColor(.red)
        case .idle:
            if shown == nil {
                Text("Unknown: Trio's latest status is more than 15 minutes old or does not say whether it smooths. "
                    + "The switch returns with a fresh status.")
            } else {
                Text("Whether Trio doses from smoothed glucose. LoopFollow follows Trio's setting.")
            }
        }
    }

    private func authenticateAndSend(_ enabled: Bool) {
        remote.clearFailure()
        AuthService.authenticate(reason: "Turn Trio's glucose smoothing \(enabled ? "on" : "off")") { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    SmoothingRemote.shared.send(enabled: enabled)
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
