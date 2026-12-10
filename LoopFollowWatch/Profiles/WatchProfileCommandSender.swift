// LoopFollow
// WatchProfileCommandSender.swift

import Foundation
import UserNotifications
import WatchConnectivity
import WatchKit

/// Sends profile commands. With Trio, the watch checks a command against the newest profiles in Nightscout, exactly
/// as the iPhone does, sends it to Trio itself and reads Trio's reply, so the iPhone need not be with the watch.
/// Otherwise LoopFollow on the iPhone checks and sends it and reports the result.
final class WatchProfileCommandSender: ObservableObject {
    static let shared = WatchProfileCommandSender()

    enum State: Equatable {
        case idle
        /// Being checked against the newest profiles, by the watch or the iPhone.
        case sending
        /// Sent to the AID app; waiting for its reply.
        case waiting
        case finished(success: Bool, title: String, message: String)
    }

    @Published private(set) var state: State = .idle

    private var timeout: DispatchWorkItem?

    /// A command the watch sent to Trio itself, until Trio's reply or the timeout resolves it.
    private struct DirectCommand {
        let commandID: String
        let command: ProfileCommand
        /// The profiles the command was checked against.
        let before: TherapyProfileSet
        let sentAt: Date
    }

    private var direct: DirectCommand?
    private var replyCheck: Timer?

    var isBusy: Bool { state == .sending || state == .waiting }

    /// True when profile commands go from the watch to Trio without the iPhone.
    static var sendsDirectly: Bool {
        WatchSessionManager.shared.config.map(WatchRemoteService.canSendTrioProfileCommands(config:)) ?? false
    }

    func activate(_ profile: WatchTherapyProfile) {
        send(["kind": "activate", "name": profile.name, "baseFingerprint": profile.fingerprint])
    }

    func delete(_ profile: WatchTherapyProfile) {
        send(["kind": "delete", "name": profile.name, "baseFingerprint": profile.fingerprint])
    }

    /// Creates `name` when `original` is nil; otherwise updates `original`, renaming it when `name` differs.
    func save(name: String, original: WatchTherapyProfile?, values: WatchProfileValues, singleTarget: Bool, reviewedActive: Bool) {
        var request: [String: Any] = [
            "kind": "save",
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "values": values.dictionary(singleTarget: singleTarget),
        ]
        if let original {
            request["originalName"] = original.name
            request["baseFingerprint"] = original.fingerprint
            request["reviewedActive"] = reviewedActive
        }
        send(request)
    }

    /// Clears a finished result once it has been shown.
    func reset() {
        guard !isBusy else { return }
        state = .idle
    }

    private func send(_ request: [String: Any]) {
        guard !isBusy else { return }
        if let config = WatchSessionManager.shared.config, WatchRemoteService.canSendTrioProfileCommands(config: config) {
            sendToTrio(request, config: config)
        } else {
            sendThroughPhone(request)
        }
    }

    // MARK: - Through the iPhone

    private func sendThroughPhone(_ request: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated else {
            finish(success: false, title: "Not Sent", message: "The connection to the iPhone isn't ready. Try again.")
            return
        }
        state = .sending
        session.sendMessage(["profileCommand": request], replyHandler: { reply in
            DispatchQueue.main.async {
                if let error = reply["error"] as? String {
                    self.finish(success: false, title: "Not Sent", message: error)
                } else if self.state == .sending {
                    self.state = .waiting
                    self.startTimeout(after: 240) { [weak self] in
                        self?.finish(success: false, title: "No Result", message: "The result didn't reach the Watch. The change may still be applied; check the profile list on the iPhone before sending again.")
                    }
                }
            }
        }, errorHandler: { _ in
            DispatchQueue.main.async {
                self.finish(success: false, title: "iPhone Not Reachable", message: "Profile changes are sent by LoopFollow on the iPhone. Keep the iPhone nearby, open LoopFollow on it, and try again.")
            }
        })
    }

    /// The iPhone forwards the AID app's reply, or its own timeout, as `profileCommandResult`.
    func receive(_ result: [String: Any]) {
        DispatchQueue.main.async {
            guard self.isBusy, self.direct == nil else { return }
            self.finish(
                success: result["success"] as? Bool ?? false,
                title: result["title"] as? String ?? "Profile Command",
                message: result["message"] as? String ?? ""
            )
        }
    }

    // MARK: - Straight to Trio

    private static let remote = ProfileRemote.trio

    private func sendToTrio(_ request: [String: Any], config: WatchConfig) {
        state = .sending
        WatchProfileSource.fetch(config: config) { document in
            guard self.state == .sending else { return }
            if let document { WatchProfileSource.show(document) }
            let current = document.map(TherapyProfileSet.init)
            let commandID = UUID().uuidString
            let checked = ProfileCommandCheck.command(
                from: request,
                current: current,
                remote: Self.remote,
                loadFailure: "The watch could not load the profiles from Nightscout, so nothing was sent. Try again."
            ) { command in
                Self.payload(for: command, commandID: commandID, config: config).flatMap { WatchRemoteService.trioPushSize($0, config: config) }
            }
            switch checked {
            case let .failure(problem):
                self.finish(success: false, title: "Not Sent", message: problem.message)
            case let .success(command):
                guard let current, let payload = Self.payload(for: command, commandID: commandID, config: config) else {
                    self.finish(success: false, title: "Not Sent", message: "The command could not be built.")
                    return
                }
                WatchRemoteService.sendTrioProfileCommand(payload, config: config) { sent, error in
                    guard self.state == .sending else { return }
                    guard sent else {
                        self.finish(success: false, title: "Not Sent", message: error ?? "The command could not be sent.")
                        return
                    }
                    self.direct = DirectCommand(commandID: commandID, command: command, before: current, sentAt: Date())
                    self.state = .waiting
                    self.startReplyCheck()
                    self.startTimeout(after: ProfileRemote.timeout) { [weak self] in self?.directTimedOut() }
                }
            }
        }
    }

    /// The push for `command`, with Trio replying to this watch as well as to the iPhone.
    private static func payload(for command: ProfileCommand, commandID: String, config: WatchConfig) -> CommandPayload? {
        guard let watchAddress = WatchRemoteService.watchReturnAddress(config: config) else { return nil }
        var payload = CommandPayload(user: config.trcUser, commandType: .switchProfile, timestamp: Date().timeIntervalSince1970)
        payload.commandID = commandID
        payload.returnNotification = WatchRemoteService.phoneReturnAddress(config: config)
        payload.watchReturnNotification = watchAddress
        switch command {
        case let .activate(profile):
            payload.profileName = profile.name
            payload.baseFingerprint = profile.fingerprint
        case let .delete(profile):
            payload.commandType = .deleteProfile
            payload.profileName = profile.name
            payload.baseFingerprint = profile.fingerprint
        case let .save(name, original, values):
            payload.commandType = .saveProfile
            payload.profileName = name
            payload.originalProfileName = original?.name
            payload.baseFingerprint = original?.fingerprint
            payload.profile = values
        case .saveScheduledSwitches:
            return nil
        }
        return payload
    }

    /// Applies a push from Trio when it answers the command the watch is waiting for. Returns true when it did.
    @discardableResult
    func receiveTrioReply(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let direct, let reply = TrioProfileReply(userInfo: userInfo), reply.commandID == direct.commandID else { return false }
        let message = reply.message ?? (reply.success ? Self.remote.successMessage(direct.command) : Self.remote.failureMessage(direct.command))
        finishDirect(ProfileCommandResult(success: reply.success, message: message, outdated: reply.outdated))
        return true
    }

    /// Looks for Trio's reply among the delivered notifications while waiting, for one that arrived while the app
    /// was in the background.
    private func startReplyCheck() {
        replyCheck?.invalidate()
        replyCheck = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.checkDeliveredReplies()
        }
    }

    func checkDeliveredReplies() {
        guard let direct else { return }
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let candidates = notifications
                .filter { $0.date >= direct.sentAt.addingTimeInterval(-5) }
                .map(\.request.content.userInfo)
            DispatchQueue.main.async {
                for userInfo in candidates where self.receiveTrioReply(userInfo) {
                    return
                }
            }
        }
    }

    /// No reply from Trio: the command counts as applied when the profiles Trio uploaded show its change.
    private func directTimedOut() {
        guard let direct, let config = WatchSessionManager.shared.config else { return }
        WatchProfileSource.fetch(config: config) { document in
            guard let current = self.direct, current.commandID == direct.commandID else { return }
            if let document { WatchProfileSource.show(document) }
            let now = document.map(TherapyProfileSet.init)
            if ProfileCommandCheck.arrived(direct.command, before: direct.before, now: now) {
                self.finishDirect(ProfileCommandResult(success: true, message: Self.remote.seenMessage(direct.command)))
            } else {
                self.finishDirect(ProfileCommandResult(success: false, message: Self.remote.timeoutMessage))
            }
        }
    }

    private func finishDirect(_ result: ProfileCommandResult) {
        guard let direct else { return }
        self.direct = nil
        replyCheck?.invalidate()
        replyCheck = nil
        finish(
            success: result.success,
            title: ProfileCommandOutcome.title(kind: direct.command.kind, success: result.success, message: result.message, remote: Self.remote),
            message: ProfileCommandOutcome.message(result, remote: Self.remote)
        )
        // Trio uploads its profiles before it replies: show them, and let the iPhone load them too.
        if let config = WatchSessionManager.shared.config {
            WatchProfileSource.fetch(config: config) { document in
                if let document { WatchProfileSource.show(document) }
            }
        }
        if WCSession.default.activationState == .activated {
            WCSession.default.transferUserInfo(["profileCommandFromWatch": true])
        }
    }

    // MARK: -

    private func startTimeout(after seconds: TimeInterval, _ action: @escaping () -> Void) {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == .waiting else { return }
            action()
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func finish(success: Bool, title: String, message: String) {
        timeout?.cancel()
        timeout = nil
        state = .finished(success: success, title: title, message: message)
        WKInterfaceDevice.current().play(success ? .success : .failure)
    }
}

/// Trio's reply to a profile command.
struct TrioProfileReply {
    static let commandTypes: Set<String> = [
        TRCCommandType.switchProfile.rawValue,
        TRCCommandType.saveProfile.rawValue,
        TRCCommandType.deleteProfile.rawValue,
    ]

    let commandID: String
    let success: Bool
    /// Trio refused because the profile changed or no longer exists there.
    let outdated: Bool
    let message: String?

    init?(userInfo: [AnyHashable: Any]) {
        guard let status = userInfo["command_status"] as? String,
              let type = userInfo["command_type"] as? String, Self.commandTypes.contains(type),
              let commandID = userInfo["command_id"] as? String, !commandID.isEmpty
        else { return nil }
        let alert = (userInfo["aps"] as? [String: Any])?["alert"] as? [String: Any]
        let result = userInfo["result"] as? String
        self.commandID = commandID
        success = status == "success"
        outdated = !success && (result == "conflict" || result == "not_found")
        message = (alert?["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}
