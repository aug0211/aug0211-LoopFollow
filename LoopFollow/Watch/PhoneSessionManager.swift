// LoopFollow
// PhoneSessionManager.swift

import Combine
import Foundation
import HealthKit
import WatchConnectivity

class PhoneSessionManager: NSObject, WCSessionDelegate {
    static let shared = PhoneSessionManager()

    private var cancellables = Set<AnyCancellable>()

    override private init() {
        super.init()
    }

    func startSession() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        observeSyncedSettings()
    }

    /// Re-sends the config whenever a value it carries changes, so settings
    /// screens don't each need their own sendConfig() call. Debounced so
    /// typing in a text field sends once, after the edit settles.
    private func observeSyncedSettings() {
        guard cancellables.isEmpty else { return }
        let s = Storage.shared
        let changes: [AnyPublisher<Void, Never>] = [
            s.url.$value.map { _ in () }.eraseToAnyPublisher(),
            s.token.$value.map { _ in () }.eraseToAnyPublisher(),
            s.shareUserName.$value.map { _ in () }.eraseToAnyPublisher(),
            s.sharePassword.$value.map { _ in () }.eraseToAnyPublisher(),
            s.shareServer.$value.map { _ in () }.eraseToAnyPublisher(),
            s.units.$value.map { _ in () }.eraseToAnyPublisher(),
            s.lowLine.$value.map { _ in () }.eraseToAnyPublisher(),
            s.highLine.$value.map { _ in () }.eraseToAnyPublisher(),
            s.timeInRangeModeRaw.$value.map { _ in () }.eraseToAnyPublisher(),
            s.remoteType.$value.map { _ in () }.eraseToAnyPublisher(),
            s.maxBolus.$value.map { _ in () }.eraseToAnyPublisher(),
            s.maxCarbs.$value.map { _ in () }.eraseToAnyPublisher(),
            s.maxProtein.$value.map { _ in () }.eraseToAnyPublisher(),
            s.maxFat.$value.map { _ in () }.eraseToAnyPublisher(),
            s.deviceToken.$value.map { _ in () }.eraseToAnyPublisher(),
            s.sharedSecret.$value.map { _ in () }.eraseToAnyPublisher(),
            s.remoteApnsKey.$value.map { _ in () }.eraseToAnyPublisher(),
            s.remoteKeyId.$value.map { _ in () }.eraseToAnyPublisher(),
            s.teamId.$value.map { _ in () }.eraseToAnyPublisher(),
            s.bundleId.$value.map { _ in () }.eraseToAnyPublisher(),
            s.productionEnvironment.$value.map { _ in () }.eraseToAnyPublisher(),
            // Fork: what Trio reports about its push token, for the watch's remote screen.
            s.trioPushTokenStatus.$value.map { _ in () }.eraseToAnyPublisher(),
            s.trioPushTokenCheckedAt.$value.map { _ in () }.eraseToAnyPublisher(),
            s.trioPushAcceptedAt.$value.map { _ in () }.eraseToAnyPublisher(),
            s.user.$value.map { _ in () }.eraseToAnyPublisher(),
            s.nsWriteAuth.$value.map { _ in () }.eraseToAnyPublisher(),
            s.lfApnsKey.$value.map { _ in () }.eraseToAnyPublisher(),
            s.lfKeyId.$value.map { _ in () }.eraseToAnyPublisher(),
            s.colorBGText.$value.map { _ in () }.eraseToAnyPublisher(),
            s.dynamicBGColor.$value.map { _ in () }.eraseToAnyPublisher(),
            s.bolusCalculatorSettings.$value.map { _ in () }.eraseToAnyPublisher(),
            s.mealWithFatProtein.$value.map { _ in () }.eraseToAnyPublisher(),
            s.namedMeals.$value.map { _ in () }.eraseToAnyPublisher(),
            s.mealReminderEnabled.$value.map { _ in () }.eraseToAnyPublisher(),
            s.mealReminderPresets.$value.map { _ in () }.eraseToAnyPublisher(),
            Observable.shared.loopFollowDeviceToken.$value.map { _ in () }.eraseToAnyPublisher(),
            Observable.shared.therapyProfiles.$value.map { _ in () }.eraseToAnyPublisher(),
            s.remoteCommands.$value.map { _ in () }.eraseToAnyPublisher(),
            s.loopRemoteCommands.$value.map { _ in () }.eraseToAnyPublisher(),
            // Whether LF Hub pushes the watch complication follows the hub connection.
            s.hubURL.$value.map { _ in () }.eraseToAnyPublisher(),
            // The watch's own LF Hub device follows the hub's features and this phone's APN key use.
            HubClient.shared.deviceKey.$value.map { _ in () }.eraseToAnyPublisher(),
            HubClient.shared.joinedWithInvite.$value.map { _ in () }.eraseToAnyPublisher(),
            HubClient.shared.hubInfo.$value.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes.map { $0.dropFirst() })
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.sendConfig() }
            .store(in: &cancellables)
    }

    private func buildConfig() -> [String: Any] {
        // LF (LoopFollow's own) APNS credentials — used by the watch to
        // populate `return_notification` so Trio acks land here on the
        // iPhone (which can then forward to the watch via WCSession).
        // Mirrors PushNotificationManager.createReturnNotificationInfo().
        let lfDeviceToken = Observable.shared.loopFollowDeviceToken.value
        let lfTeamId = BuildDetails.default.teamID ?? ""
        let lfBundleId = Bundle.main.bundleIdentifier ?? ""
        let lfProductionEnv = BuildDetails.default.isTestFlightBuild()

        // Resolved here rather than on the watch: the phone's coloring
        // thresholds depend on timeInRangeMode, which the watch never sees.
        let bgColorThresholds = UnitSettingsStore.shared.effectiveThresholds()

        var config: [String: Any] = [
            "nsURL": Storage.shared.url.value,
            "nsToken": Storage.shared.token.value,
            "dexUsername": Storage.shared.shareUserName.value,
            "dexPassword": Storage.shared.sharePassword.value,
            "dexServer": Storage.shared.shareServer.value,
            "units": Storage.shared.units.value,
            "lowLine": Storage.shared.lowLine.value,
            "highLine": Storage.shared.highLine.value,
            "remoteType": Storage.shared.remoteType.value.rawValue,
            "maxBolus": Storage.shared.maxBolus.value.doubleValue(for: .internationalUnit()),
            "maxCarbs": Storage.shared.maxCarbs.value.doubleValue(for: .gram()),
            "trcDeviceToken": Storage.shared.deviceToken.value,
            "trcSharedSecret": Storage.shared.sharedSecret.value,
            "trcApnsKey": Storage.shared.remoteApnsKey.value,
            "trcKeyId": Storage.shared.remoteKeyId.value,
            "trcTeamId": Storage.shared.teamId.value ?? "",
            "trcBundleId": Storage.shared.bundleId.value,
            "trcProductionEnv": Storage.shared.productionEnvironment.value,
            "trcTokenStatus": Storage.shared.trioPushTokenStatus.value,
            "trcTokenCheckedAt": Storage.shared.trioPushTokenCheckedAt.value?.timeIntervalSince1970 ?? 0,
            // An acceptance counts only for the token Trio has now.
            "trcTokenAcceptedAt": Storage.shared.trioPushAcceptedToken.value == Storage.shared.deviceToken.value
                ? Storage.shared.trioPushAcceptedAt.value?.timeIntervalSince1970 ?? 0 : 0,
            "trcUser": Storage.shared.user.value,
            "nsWriteAuth": Storage.shared.nsWriteAuth.value,
            "lfDeviceToken": lfDeviceToken,
            "lfApnsKey": Storage.shared.lfApnsKey.value,
            "lfKeyId": Storage.shared.lfKeyId.value,
            "lfTeamId": lfTeamId,
            "lfBundleId": lfBundleId,
            "lfProductionEnv": lfProductionEnv,
            "colorBGText": Storage.shared.colorBGText.value,
            "dynamicBGColor": Storage.shared.dynamicBGColor.value,
            "bgColorLow": bgColorThresholds.low,
            "bgColorHigh": bgColorThresholds.high,
            "bolusCalculatorSettings": Storage.shared.bolusCalculatorSettings.value.dictionary,
            "mealWithFatProtein": Storage.shared.mealWithFatProtein.value,
            "maxProtein": Storage.shared.maxProtein.value.doubleValue(for: .gram()),
            "maxFat": Storage.shared.maxFat.value.doubleValue(for: .gram()),
            "namedMeals": Self.watchNamedMeals(),
            "mealReminderEnabled": Storage.shared.mealReminderEnabled.value,
            "mealReminderPresets": MealReminder.sanitizedPresets(Storage.shared.mealReminderPresets.value),
        ]
        if let profiles = WatchProfileBridge.configEntry() {
            config["therapyProfiles"] = profiles
        }
        // LF Hub pushes the complication each new reading, so the watch's own reloads are the fallback.
        config["hubWatchPush"] = WatchWidgetPush.hubPushes
        // Fork: the watch face's large complication shows the first three Live Activity grid slots.
        config["complicationSlots"] = LAAppGroupSettings.slots().prefix(3).map(\.rawValue)
        config["complicationSimple"] = WatchComplicationLook.simple
        // The watch joins LF Hub as its own device.
        WatchHubLink.addConfig(to: &config)
        // Pager's hold time and buttons.
        config["pager"] = Storage.shared.pagerSettings.value.data
        // Each alarm's own snoozes for its alert on the watch.
        config[AlarmSnoozeActions.configKey] = AlarmQuickSnooze.watchConfig
        return config
    }

    /// Saved meals for the Watch's meal picker, most eaten first.
    private static func watchNamedMeals() -> [[String: Any]] {
        let usage = NamedMealSearch.usage(from: Storage.shared.mealOccurrences.value)
        return Storage.shared.namedMeals.value
            .sorted {
                let lhs = usage[$0.id]?.count ?? 0
                let rhs = usage[$1.id]?.count ?? 0
                return lhs == rhs ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending : lhs > rhs
            }
            .prefix(40)
            .map { meal -> [String: Any] in ["name": meal.name, "carbs": meal.carbs, "fat": meal.fat, "protein": meal.protein] }
    }

    func sendConfig() {
        guard WCSession.default.activationState == .activated else { return }
        let config = buildConfig()
        try? WCSession.default.updateApplicationContext(config)

        // Also send via message for immediate delivery if Watch is reachable
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(config, replyHandler: nil, errorHandler: nil)
        }
    }

    // MARK: - WCSessionDelegate

    func session(_: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error _: Error?) {
        if activationState == .activated {
            sendConfig()
        }
    }

    func sessionDidBecomeInactive(_: WCSession) {}

    func sessionDidDeactivate(_: WCSession) {
        WCSession.default.activate()
    }

    // Re-send config when Watch becomes reachable (handles fresh install)
    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable {
            sendConfig()
        }
    }

    // Handle Watch requesting config via applicationContext
    func session(_: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if applicationContext["requestConfig"] != nil {
            refreshProfileIfAsked(applicationContext)
            sendConfig()
        }
    }

    // Handle Watch requesting config via sendMessage (with reply)
    func session(_: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if let request = message["profileCommand"] as? [String: Any] {
            WatchProfileBridge.handle(request, reply: replyHandler)
        } else if message[WatchHubMessage.inviteRequest] != nil {
            Task { @MainActor in
                let answer = await WatchHubLink.invite()
                replyHandler(answer)
            }
        } else if message["requestConfig"] != nil {
            refreshProfileIfAsked(message)
            let config = buildConfig()
            replyHandler(config)
            // Also update application context so it's cached
            try? WCSession.default.updateApplicationContext(config)
        } else {
            replyHandler([:])
        }
    }

    func session(_: WCSession, didReceiveMessage message: [String: Any]) {
        if message["requestConfig"] != nil {
            refreshProfileIfAsked(message)
            sendConfig()
        }
    }

    /// Tells the watch that a meal reminder it rings was cancelled on this iPhone. Delivered
    /// when the watch is next in reach.
    func sendMealReminderCancel(commandID: String) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled
        else { return }
        WCSession.default.transferUserInfo(["mealReminderCancel": commandID])
    }

    // Handle Watch requesting config via transferUserInfo
    func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        // The watch complication's push token, for LF Hub; the client settings upload it.
        if let info = userInfo[WatchWidgetPush.userInfoKey] as? [String: Any] {
            if let push = WatchWidgetPush(dictionary: info), push.saveFromWatch() {
                DispatchQueue.main.async { self.sendConfig() }
            }
            return
        }
        if let commandID = userInfo["mealReminderCancel"] as? String {
            Task { @MainActor in MealReminderCenter.shared.cancel(commandID: commandID, on: "the watch") }
            return
        }
        // The watch as its own LF Hub device: its invite, the device it is, and alarms handled on it.
        if userInfo[WatchHubMessage.inviteRequest] != nil {
            Task { @MainActor in
                let answer = await WatchHubLink.invite()
                WatchHubLink.sendToWatch(answer)
            }
            return
        }
        if let device = userInfo[WatchHubMessage.watchDevice] as? [String: Any] {
            if WatchHubLink.save(device) {
                DispatchQueue.main.async { self.sendConfig() }
            }
            return
        }
        if let handled = userInfo[WatchHubMessage.alarmHandled] as? [String: Any] {
            Task { @MainActor in WatchHubLink.handledOnWatch(handled) }
            return
        }
        if let reminder = userInfo["mealReminderSet"] as? [String: Any],
           let commandID = reminder["commandID"] as? String,
           let commandType = reminder["commandType"] as? String,
           let minutes = (reminder["minutes"] as? NSNumber)?.intValue
        {
            func number(_ key: String) -> Double { (reminder[key] as? NSNumber)?.doubleValue ?? 0 }
            let sentAt = (reminder["date"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date()
            let carbs = number("carbs")
            let bolus = number("bolus")
            Task { @MainActor in
                MealReminderCenter.shared.register(commandID: commandID, commandType: commandType, minutes: minutes,
                                                   carbs: carbs, bolus: bolus, sentAt: sentAt)
            }
            return
        }
        if let bolus = userInfo["remoteBolusSent"] as? [String: Any],
           let units = (bolus["units"] as? NSNumber)?.doubleValue,
           let date = (bolus["date"] as? NSNumber)?.doubleValue
        {
            let sender = bolus["sender"] as? String ?? Storage.shared.user.value
            RemoteBolusAttribution.shared.recordSent(
                units: units,
                date: Date(timeIntervalSince1970: date),
                sender: sender,
                device: RemoteBolusAttribution.watchDeviceName
            )
            return
        }
        if let meal = userInfo["remoteMealSent"] as? [String: Any],
           let date = (meal["date"] as? NSNumber)?.doubleValue
        {
            func number(_ key: String) -> Double { (meal[key] as? NSNumber)?.doubleValue ?? 0 }
            RemoteBolusAttribution.shared.recordMeal(
                carbs: number("carbs"),
                fat: number("fat"),
                protein: number("protein"),
                entryDate: (meal["entryDate"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
                date: Date(timeIntervalSince1970: date),
                sender: meal["sender"] as? String ?? Storage.shared.user.value,
                device: RemoteBolusAttribution.watchDeviceName
            )
            return
        }
        if let override = userInfo["remoteOverrideSent"] as? [String: Any],
           let name = override["name"] as? String,
           let date = (override["date"] as? NSNumber)?.doubleValue
        {
            RemoteBolusAttribution.shared.recordOverride(
                name: name,
                date: Date(timeIntervalSince1970: date),
                sender: override["sender"] as? String ?? Storage.shared.user.value,
                device: RemoteBolusAttribution.watchDeviceName
            )
            return
        }
        // The watch sent a profile command to Trio itself: load the profiles Trio uploaded.
        if userInfo["profileCommandFromWatch"] != nil {
            DispatchQueue.main.async {
                MainViewController.shared?.webLoadNSProfile()
            }
            return
        }
        if userInfo["requestConfig"] != nil {
            refreshProfileIfAsked(userInfo)
            sendConfig()
        }
    }

    /// The Watch was told Trio's push token is no longer valid: re-read Trio's
    /// profile from Nightscout. A changed token is sent to the Watch by the
    /// settings sync as soon as it's stored.
    private func refreshProfileIfAsked(_ request: [String: Any]) {
        guard request["refreshProfile"] != nil else { return }
        DispatchQueue.main.async {
            MainViewController.shared?.webLoadNSProfile()
        }
    }
}
