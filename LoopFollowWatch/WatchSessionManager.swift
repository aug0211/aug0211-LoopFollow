// LoopFollow
// WatchSessionManager.swift

import Foundation
import WatchConnectivity

class WatchSessionManager: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchSessionManager()

    @Published var config: WatchConfig?

    override private init() {
        super.init()
        // Load cached config on startup
        config = WatchConfig.loadFromDefaults()
    }

    func startSession() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Request the iPhone app to re-send its config via all available channels.
    /// With `refreshProfile`, the iPhone first re-reads Trio's profile from
    /// Nightscout (for example to pick up Trio's new push token after Trio was
    /// rebuilt or reinstalled), and the updated config follows on its own.
    func requestConfigFromPhone(refreshProfile: Bool = false) {
        guard WCSession.default.activationState == .activated else { return }
        var request: [String: Any] = ["requestConfig": true]
        if refreshProfile { request["refreshProfile"] = true }

        // sendMessage is the fastest path — works if iPhone app is reachable
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(request, replyHandler: { reply in
                // iPhone may reply with config directly
                if reply["nsURL"] != nil || reply["dexUsername"] != nil {
                    self.handleReceivedConfig(reply)
                }
            }, errorHandler: { _ in })
        }

        // transferUserInfo is queued and delivered even if iPhone app isn't running
        WCSession.default.transferUserInfo(request)
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith _: WCSessionActivationState, error: Error?) {
        if let error = error {
            print("WCSession activation failed: \(error.localizedDescription)")
            return
        }

        // On activation, check for any previously sent application context
        let received = session.receivedApplicationContext
        if !received.isEmpty, received["nsURL"] != nil || received["dexUsername"] != nil {
            handleReceivedConfig(received)
        }

        // Always request config from iPhone — covers fresh install and stale cache
        if config == nil {
            requestConfigFromPhone()
        }
        sendWidgetPushIfNeeded()
        Task { @MainActor in WatchHub.shared.sync() }
    }

    func session(_: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handleReceivedConfig(applicationContext)
    }

    func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        handleReceivedConfig(userInfo)
    }

    func session(_: WCSession, didReceiveMessage message: [String: Any]) {
        handleReceivedConfig(message)
    }

    private func handleReceivedConfig(_ dict: [String: Any]) {
        // A meal reminder the watch rings was cancelled on the iPhone.
        if let commandID = dict["mealReminderCancel"] as? String {
            Task { @MainActor in WatchMealReminders.shared.end(commandID: commandID) }
            return
        }
        if let result = dict["profileCommandResult"] as? [String: Any] {
            WatchProfileCommandSender.shared.receive(result)
            return
        }
        // The iPhone's answer to the watch's request for an LF Hub invite.
        if dict[WatchHubMessage.invite] != nil {
            Task { @MainActor in WatchHub.shared.receive(dict) }
            return
        }
        // Ignore if this is a requestConfig message from Watch itself
        guard dict["requestConfig"] == nil else { return }
        // Ignore if it doesn't look like a config (needs at least one data source key)
        guard dict["nsURL"] != nil || dict["dexUsername"] != nil else { return }

        // Pager's hold time and buttons, set on the iPhone.
        let pagerSettings = PagerSettings(data: dict["pager"] as? Data)
        Task { @MainActor in WatchPager.shared.receive(settings: pagerSettings) }
        // Each of the iPhone's alarms' own snoozes, for its alerts here.
        WatchHubAlarms.receive(snoozes: dict[AlarmSnoozeActions.configKey] as? Data)

        DispatchQueue.main.async {
            var newConfig = WatchConfig(from: dict)
            // Keep profiles the watch loaded from Nightscout itself when they are from a newer upload.
            if let shown = self.config?.therapyProfiles, let shownAt = shown.uploadedAt,
               let incomingAt = newConfig.therapyProfiles?.uploadedAt, shownAt > incomingAt
            {
                newConfig.therapyProfiles = shown
                newConfig.therapyProfilesSource = self.config?.therapyProfilesSource
            }
            newConfig.saveToDefaults()
            self.config = newConfig
            // The watch's own LF Hub device follows the iPhone's hub.
            Task { @MainActor in WatchHub.shared.sync() }
        }
    }

    // MARK: - Complication push token

    private static let sentWidgetPushKey = "sentWidgetPush"
    private static let sentWidgetPushAtKey = "sentWidgetPushAt"

    /// Sends the iPhone the complication's WidgetKit push token when it changed, and once a day
    /// anyway, so LF Hub can push the complication a reload on each new reading. The widget
    /// extension cannot reach the iPhone itself; it leaves the token in the App Group.
    func sendWidgetPushIfNeeded() {
        DispatchQueue.main.async {
            let session = WCSession.default
            guard session.activationState == .activated, var push = WatchWidgetPush.loadFromAppGroup() else { return }
            push.appBundleId = Bundle.main.bundleIdentifier
            let info = push.dictionary as NSDictionary
            let defaults = UserDefaults.standard
            let sent = defaults.dictionary(forKey: WatchSessionManager.sentWidgetPushKey).map { $0 as NSDictionary }
            let sentAt = Date(timeIntervalSince1970: defaults.double(forKey: WatchSessionManager.sentWidgetPushAtKey))
            guard sent != info || Date().timeIntervalSince(sentAt) > 24 * 3600 else { return }
            for transfer in session.outstandingUserInfoTransfers where transfer.userInfo[WatchWidgetPush.userInfoKey] != nil {
                transfer.cancel()
            }
            session.transferUserInfo([WatchWidgetPush.userInfoKey: push.dictionary])
            defaults.set(push.dictionary, forKey: WatchSessionManager.sentWidgetPushKey)
            defaults.set(Date().timeIntervalSince1970, forKey: WatchSessionManager.sentWidgetPushAtKey)
        }
    }

    /// Shows profiles the watch loaded from Nightscout itself, unless the ones shown are from a newer upload.
    func updateTherapyProfiles(_ entry: [String: Any]) {
        DispatchQueue.main.async {
            guard var config = self.config, let incoming = WatchProfileSet(entry) else { return }
            if let shownAt = config.therapyProfiles?.uploadedAt, let incomingAt = incoming.uploadedAt, incomingAt < shownAt {
                return
            }
            config.therapyProfiles = incoming
            config.therapyProfilesSource = entry as NSDictionary
            guard config != self.config else { return }
            config.saveToDefaults()
            self.config = config
        }
    }
}
