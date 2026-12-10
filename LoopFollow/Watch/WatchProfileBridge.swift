// LoopFollow
// WatchProfileBridge.swift

import Combine
import Foundation
import WatchConnectivity

/// Remote profiles on the Watch. The iPhone sends the Watch the profiles, the edit limits and the commands the
/// AID app accepts. The Watch edits, confirms and hands a command back; the iPhone runs the same checks as its
/// own review (fresh profiles from Nightscout, the limits, the push size), sends it, and forwards the result.
/// Loop commands always go through the iPhone. A watch that can send Trio commands itself sends them straight to
/// Trio with the same checks and reads Trio's reply; it then only asks the iPhone to load the new profiles.
enum WatchProfileBridge {
    // MARK: - Profiles for the Watch

    static var remote: ProfileRemote? {
        switch Storage.shared.remoteType.value {
        case .trc: return .trio
        case .loopAPNS: return .loop
        case .none: return nil
        }
    }

    /// The `therapyProfiles` entry of the Watch config, or nil when there is nothing to offer.
    static func configEntry() -> [String: Any]? {
        guard let remote, let set = Observable.shared.therapyProfiles.value else { return nil }
        let commands = remote.acceptedCommands(
            profileDocument: Storage.shared.remoteCommands.value,
            loopDeviceStatus: Storage.shared.loopRemoteCommands.value
        )
        return WatchProfileEntry.make(remote: remote, set: set, commands: commands)
    }

    // MARK: - Commands from the Watch

    private static var resultWatchers: [String: AnyCancellable] = [:]

    /// Handles `["profileCommand": [...]]` from the Watch. Replies at once with `["error": message]` when nothing
    /// is sent, or `["sent": true]`; the result follows later as `["profileCommandResult": [...]]`.
    static func handle(_ request: [String: Any], reply: @escaping ([String: Any]) -> Void) {
        DispatchQueue.main.async {
            guard let remote else {
                reply(["error": "Remote control is not set up in LoopFollow on the iPhone."])
                return
            }
            if ProfileCommandFlow.isAnyPending(RemoteCommandTracker.shared, remote: remote) {
                reply(["error": "Another profile command is still waiting for \(remote.appName). Try again once it has finished."])
                return
            }
            // Check against the newest profiles, exactly as the iPhone's own review does.
            ProfileCommandFlow.fetchProfileSet { current in
                switch command(from: request, current: current, remote: remote) {
                case let .failure(problem):
                    reply(["error": problem.message])
                case let .success(command):
                    send(command, to: remote, reply: reply)
                }
            }
        }
    }

    private static func command(from request: [String: Any], current: TherapyProfileSet?, remote: ProfileRemote) -> Result<ProfileCommand, ProfileCommandCheck.Problem> {
        ProfileCommandCheck.command(
            from: request,
            current: current,
            remote: remote,
            loadFailure: "LoopFollow on the iPhone could not load the profiles from Nightscout, so nothing was sent. Try again."
        ) { pushSize($0, remote: remote) }
    }

    private static func pushSize(_ command: ProfileCommand, remote: ProfileRemote) -> Int? {
        guard case let .save(name, original, values) = command else { return nil }
        switch remote {
        case .loop:
            return LoopAPNSService().profileSavePushSize(name: name, originalName: original?.name, baseFingerprint: original?.fingerprint, values: values)
        case .trio:
            return PushNotificationManager().profileSavePushSize(name: name, originalName: original?.name, baseFingerprint: original?.fingerprint, values: values)
        }
    }

    private static func send(_ command: ProfileCommand, to remote: ProfileRemote, reply: @escaping ([String: Any]) -> Void) {
        let key = remote.key(for: command)
        LogManager.shared.log(category: .apns, message: "Sending \(command.kind.rawValue) for the Watch")
        // Forward the reply from the AID app (or the timeout) to the Watch once it arrives.
        // Skips the current value, which may hold the result of an earlier command under this key.
        resultWatchers[key] = RemoteCommandTracker.shared.$states
            .dropFirst()
            .compactMap { $0[key] }
            .first(where: { state in
                if case .done = state { return true }
                return false
            })
            .receive(on: DispatchQueue.main)
            .sink { state in
                resultWatchers[key] = nil
                guard case let .done(success, message, outdated) = state else { return }
                RemoteCommandTracker.shared.consume(key: key)
                let result = ProfileCommandResult(success: success, message: message, outdated: outdated)
                forward([
                    "kind": command.kind.rawValue,
                    "success": success,
                    "title": ProfileCommandFlow.resultTitle(kind: command.kind, success: success, message: message, remote: remote),
                    "message": ProfileCommandFlow.resultMessage(result, remote: remote),
                ])
            }
        RemoteCommandTracker.shared.sendProfileCommand(command, to: remote) { sent, error in
            DispatchQueue.main.async {
                if sent {
                    reply(["sent": true])
                } else {
                    resultWatchers[key] = nil
                    reply(["error": error ?? "The command could not be sent."])
                }
            }
        }
    }

    /// Sends a command's result to the Watch: at once when it is reachable, queued otherwise.
    private static func forward(_ result: [String: Any]) {
        let message: [String: Any] = ["profileCommandResult": result]
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { _ in
                session.transferUserInfo(message)
            }
        } else {
            session.transferUserInfo(message)
        }
    }
}
