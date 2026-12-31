// LoopFollow
// WatchConfig.swift

import Foundation

/// A saved meal from the iPhone, for the Watch meal picker.
struct WatchNamedMeal: Equatable, Hashable {
    let name: String
    let carbs: Double
    let fat: Double
    let protein: Double
}

struct WatchConfig: Equatable {
    var nsURL: String
    var nsToken: String
    var dexUsername: String
    var dexPassword: String
    var dexServer: String // "US" or "NON_US"
    var units: String // "mg/dL" or "mmol/L"
    var lowLine: Double
    var highLine: Double

    // Remote control fields
    var remoteType: String // "None", "Nightscout", "Trio Remote Control", "Loop APNS"
    var maxBolus: Double
    var maxCarbs: Double

    // TRC APNS credentials
    var trcDeviceToken: String
    var trcSharedSecret: String
    var trcApnsKey: String
    var trcKeyId: String
    var trcTeamId: String
    var trcBundleId: String
    var trcProductionEnv: Bool
    var trcUser: String
    /// Fork: what Trio reports about its push token ("ok", "rejected" or empty), when it checked, and when
    /// Apple last accepted a command from the iPhone for it; a time of 0 is none.
    var trcTokenStatus: String
    var trcTokenCheckedAt: Double
    var trcTokenAcceptedAt: Double

    // LoopFollow's own APNS credentials — used to populate
    // `return_notification` so Trio's ack lands on the iPhone, and, with
    // the watch's own push token, `watch_return_notification`.
    var lfDeviceToken: String
    var lfApnsKey: String
    var lfKeyId: String
    var lfTeamId: String
    var lfBundleId: String
    var lfProductionEnv: Bool

    // Nightscout write auth
    var nsWriteAuth: Bool

    // BG coloring (synced from iPhone)
    var colorBGText: Bool
    var dynamicBGColor: Bool
    /// Already resolved on the phone from its timeInRangeMode, so the watch
    /// colors from the same thresholds the phone does.
    var bgColorLow: Double
    var bgColorHigh: Double

    // Meal settings (synced from iPhone)
    var bolusCalculatorSettings: BolusCalculatorSettings
    var mealWithFatProtein: Bool
    var maxProtein: Double
    var maxFat: Double
    /// Saved meals, most eaten first (synced from iPhone).
    var namedMeals: [WatchNamedMeal]
    /// "Remind me to eat" on the bolus confirmation, with the iPhone's quick times.
    var mealReminderEnabled: Bool
    var mealReminderPresets: [Int]

    /// LF Hub pushes the complication each new reading (the iPhone uploaded its push token).
    var hubWatchPush: Bool

    /// The iPhone's first three Grid Slots - Live Activity, by their stored names: the chips of
    /// the watch face's large complication.
    var complicationSlots: [String]
    /// The large complication as it was before the chips, chosen on the iPhone.
    var complicationSimple: Bool

    /// LF Hub as the iPhone offers it for the watch's own device (`WatchHub`): its address while
    /// the iPhone is connected to a hub that sends a phone's alarms to its watch, empty while
    /// not, and nil while the iPhone has not said.
    var hubURL: String?
    /// The APN key the hub pushes to the watch with, as for the iPhone: "own" (LoopFollow's own,
    /// which the watch sends), "shared" (the key the hub shares for the app) or "none".
    var hubWatchKey: String
    /// The iPhone's hub client settings as JSON, which the watch's device uploads as its own.
    var hubClientSettings: Data?
    /// The watch's hub device as the iPhone knows it.
    var hubWatchDeviceID: String?
    /// Fork: whose the watch is, from the iPhone's name on the hub ("Dad" of "Dad’s iPhone 17 Pro"), for
    /// the name the watch gives itself there.
    var hubWatchOwner: String?

    /// Remote profiles, as the iPhone sent them; nil when profile commands aren't available.
    var therapyProfilesSource: NSDictionary?
    var therapyProfiles: WatchProfileSet?

    var hasDexcomCredentials: Bool {
        !dexUsername.isEmpty && !dexPassword.isEmpty
    }

    var hasNightscoutURL: Bool {
        !nsURL.isEmpty
    }

    var hasAnySource: Bool {
        hasDexcomCredentials || hasNightscoutURL
    }

    var remoteEnabled: Bool {
        remoteType != "None"
    }

    /// Trio can confirm commands to this watch, which then rings the meal reminder, or else to
    /// the iPhone, which rings it.
    var offersMealReminder: Bool {
        guard mealReminderEnabled, remoteType == "Trio Remote Control",
              !lfApnsKey.isEmpty, !lfKeyId.isEmpty, !lfTeamId.isEmpty
        else { return false }
        return WatchPushToken.current != nil || (!lfDeviceToken.isEmpty && !lfBundleId.isEmpty)
    }

    var hubClientSettingsObject: [String: Any]? {
        hubClientSettings.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    var dexServerURL: String {
        dexServer == "US"
            ? "https://share2.dexcom.com"
            : "https://shareous1.dexcom.com"
    }

    func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "nsURL": nsURL,
            "nsToken": nsToken,
            "dexUsername": dexUsername,
            "dexPassword": dexPassword,
            "dexServer": dexServer,
            "units": units,
            "lowLine": lowLine,
            "highLine": highLine,
            "remoteType": remoteType,
            "maxBolus": maxBolus,
            "maxCarbs": maxCarbs,
            "trcDeviceToken": trcDeviceToken,
            "trcSharedSecret": trcSharedSecret,
            "trcApnsKey": trcApnsKey,
            "trcKeyId": trcKeyId,
            "trcTeamId": trcTeamId,
            "trcBundleId": trcBundleId,
            "trcProductionEnv": trcProductionEnv,
            "trcTokenStatus": trcTokenStatus,
            "trcTokenCheckedAt": trcTokenCheckedAt,
            "trcTokenAcceptedAt": trcTokenAcceptedAt,
            "trcUser": trcUser,
            "lfDeviceToken": lfDeviceToken,
            "lfApnsKey": lfApnsKey,
            "lfKeyId": lfKeyId,
            "lfTeamId": lfTeamId,
            "lfBundleId": lfBundleId,
            "lfProductionEnv": lfProductionEnv,
            "nsWriteAuth": nsWriteAuth,
            "colorBGText": colorBGText,
            "dynamicBGColor": dynamicBGColor,
            "bgColorLow": bgColorLow,
            "bgColorHigh": bgColorHigh,
            "bolusCalculatorSettings": bolusCalculatorSettings.dictionary,
            "mealWithFatProtein": mealWithFatProtein,
            "maxProtein": maxProtein,
            "maxFat": maxFat,
            "namedMeals": namedMeals.map { meal -> [String: Any] in ["name": meal.name, "carbs": meal.carbs, "fat": meal.fat, "protein": meal.protein] },
            "mealReminderEnabled": mealReminderEnabled,
            "mealReminderPresets": mealReminderPresets,
            "hubWatchPush": hubWatchPush,
            "complicationSlots": complicationSlots,
            "complicationSimple": complicationSimple,
        ]
        if let therapyProfilesSource {
            dict["therapyProfiles"] = therapyProfilesSource
        }
        if let hubURL { dict["hubURL"] = hubURL }
        dict["hubWatchKey"] = hubWatchKey
        if let hubClientSettings { dict["hubClientSettings"] = hubClientSettings }
        if let hubWatchDeviceID { dict["hubWatchDeviceID"] = hubWatchDeviceID }
        if let hubWatchOwner { dict["hubWatchOwner"] = hubWatchOwner }
        return dict
    }

    init(from dict: [String: Any]) {
        nsURL = dict["nsURL"] as? String ?? ""
        nsToken = dict["nsToken"] as? String ?? ""
        dexUsername = dict["dexUsername"] as? String ?? ""
        dexPassword = dict["dexPassword"] as? String ?? ""
        dexServer = dict["dexServer"] as? String ?? "US"
        units = dict["units"] as? String ?? "mg/dL"
        lowLine = dict["lowLine"] as? Double ?? 70.0
        highLine = dict["highLine"] as? Double ?? 180.0
        remoteType = dict["remoteType"] as? String ?? "None"
        maxBolus = dict["maxBolus"] as? Double ?? 10.0
        maxCarbs = dict["maxCarbs"] as? Double ?? 100.0
        trcDeviceToken = dict["trcDeviceToken"] as? String ?? ""
        trcSharedSecret = dict["trcSharedSecret"] as? String ?? ""
        trcApnsKey = dict["trcApnsKey"] as? String ?? ""
        trcKeyId = dict["trcKeyId"] as? String ?? ""
        trcTeamId = dict["trcTeamId"] as? String ?? ""
        trcBundleId = dict["trcBundleId"] as? String ?? ""
        trcProductionEnv = dict["trcProductionEnv"] as? Bool ?? false
        trcTokenStatus = dict["trcTokenStatus"] as? String ?? ""
        trcTokenCheckedAt = dict["trcTokenCheckedAt"] as? Double ?? 0
        trcTokenAcceptedAt = dict["trcTokenAcceptedAt"] as? Double ?? 0
        trcUser = dict["trcUser"] as? String ?? ""
        lfDeviceToken = dict["lfDeviceToken"] as? String ?? ""
        lfApnsKey = dict["lfApnsKey"] as? String ?? ""
        lfKeyId = dict["lfKeyId"] as? String ?? ""
        lfTeamId = dict["lfTeamId"] as? String ?? ""
        lfBundleId = dict["lfBundleId"] as? String ?? ""
        lfProductionEnv = dict["lfProductionEnv"] as? Bool ?? false
        nsWriteAuth = dict["nsWriteAuth"] as? Bool ?? false
        colorBGText = dict["colorBGText"] as? Bool ?? true
        dynamicBGColor = dict["dynamicBGColor"] as? Bool ?? false
        bgColorLow = dict["bgColorLow"] as? Double ?? 70.0
        bgColorHigh = dict["bgColorHigh"] as? Double ?? 180.0
        bolusCalculatorSettings = BolusCalculatorSettings(dictionary: dict["bolusCalculatorSettings"] as? [String: Any] ?? [:])
        mealWithFatProtein = dict["mealWithFatProtein"] as? Bool ?? false
        maxProtein = dict["maxProtein"] as? Double ?? 30.0
        maxFat = dict["maxFat"] as? Double ?? 30.0
        namedMeals = (dict["namedMeals"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let name = entry["name"] as? String else { return nil }
            func number(_ key: String) -> Double { (entry[key] as? NSNumber)?.doubleValue ?? 0 }
            return WatchNamedMeal(name: name, carbs: number("carbs"), fat: number("fat"), protein: number("protein"))
        }
        mealReminderEnabled = dict["mealReminderEnabled"] as? Bool ?? false
        mealReminderPresets = MealReminder.sanitizedPresets(
            (dict["mealReminderPresets"] as? [NSNumber])?.map(\.intValue) ?? MealReminder.defaultPresets
        )
        hubWatchPush = dict["hubWatchPush"] as? Bool ?? false
        complicationSlots = dict["complicationSlots"] as? [String] ?? ComplicationChips.defaultSlots
        complicationSimple = dict["complicationSimple"] as? Bool ?? false
        hubURL = dict["hubURL"] as? String
        hubWatchKey = dict["hubWatchKey"] as? String ?? ""
        hubClientSettings = dict["hubClientSettings"] as? Data
        hubWatchDeviceID = dict["hubWatchDeviceID"] as? String
        hubWatchOwner = dict["hubWatchOwner"] as? String
        let profiles = dict["therapyProfiles"] as? [String: Any]
        therapyProfilesSource = profiles.map { $0 as NSDictionary }
        therapyProfiles = WatchProfileSet(profiles)
    }

    func saveToDefaults() {
        let defaults = UserDefaults.standard
        defaults.set(toDictionary(), forKey: "watchConfig")

        // Also mirror NS credentials to the App Group so the widget extension
        // (a separate process) can fetch BG directly from Nightscout.
        if let shared = UserDefaults(suiteName: WidgetData.appGroupID) {
            shared.set(nsURL, forKey: "nsURL")
            shared.set(nsToken, forKey: "nsToken")

            // Complications run in their own process and read these directly.
            shared.set(colorBGText, forKey: "colorBGText")
            shared.set(dynamicBGColor, forKey: "dynamicBGColor")
            shared.set(bgColorLow, forKey: "bgColorLow")
            shared.set(bgColorHigh, forKey: "bgColorHigh")
        }
        ComplicationRefresh.hubPushes = hubWatchPush
    }

    static func loadFromDefaults() -> WatchConfig? {
        guard let dict = UserDefaults.standard.dictionary(forKey: "watchConfig") else {
            return nil
        }
        return WatchConfig(from: dict)
    }
}
