// LoopFollow
// WatchHubLink.swift

import Foundation
import WatchConnectivity

/// The iPhone's side of the watch as its own LF Hub device (WatchHub on the watch): it makes
/// the watch's invite, whatever this phone's role, keeps which device the watch is and names it
/// to the hub in the client settings, so the hub sends the watch this phone's alarms when the
/// phone does not take them, and keeps a snooze tapped on the watch.
enum WatchHubLink {
    /// The watch's device at a hub, as the watch last said.
    struct WatchDevice: Codable, Equatable {
        var deviceID: UUID
        var hubURL: String
    }

    /// The client setting the hub reads the watch's device from.
    static let clientSettingKey = "lfWatchDevice"
    /// The client setting with the ids of the alarms this phone sounds as critical alerts, which the
    /// hub sends as critical alerts, to the phone and in its copies for the watch.
    static let criticalAlarmsKey = "lfCriticalAlarms"
    private static let storageKey = "watchHubDevice"

    static var watchDevice: WatchDevice? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(WatchDevice.self, from: data)
    }

    /// The watch's device while it is a device of the hub this phone is connected to.
    static var linkedWatch: WatchDevice? {
        guard HubClient.shared.isConnected, let device = watchDevice,
              WatchHubMessage.sameHub(device.hubURL, Storage.shared.hubURL.value)
        else { return nil }
        return device
    }

    /// This phone is connected to a hub that sends a phone's alarms to the watch it names, and lets
    /// a phone of any role invite its watch.
    static var offered: Bool {
        HubClient.shared.isConnected && HubClient.shared.offers(WatchHubMessage.hubFeature)
            && HubClient.shared.offers(WatchHubMessage.inviteFeature)
    }

    /// The APN key the hub pushes to the watch with, as for this phone: LoopFollow's own, which the
    /// watch sends ("own"), the key the hub shares for this app ("shared"), or none yet ("none").
    static var pushKey: String {
        switch HubClient.apnsKeyUse(keyId: Storage.shared.lfKeyId.value, key: Storage.shared.lfApnsKey.value,
                                    sentFingerprint: "", hubSharesKeys: HubClient.shared.offers("sharedApnsKey"),
                                    ownKeyAllowed: !HubClient.shared.joinedWithInvite.value)
        {
        case .own: return "own"
        case .shared: return "shared"
        case .none: return "none"
        }
    }

    /// The watch's part of the config: the hub, the APN key the watch pushes with, the client
    /// settings the watch's device uploads as its own, and the device this phone knows the
    /// watch as. Left out before the first unlock, while the hub settings read empty.
    static func addConfig(to config: inout [String: Any]) {
        guard StorageReadiness.ready.value else { return }
        guard offered, let base = try? HubClient.hubBase(Storage.shared.hubURL.value) else {
            config["hubURL"] = ""
            return
        }
        config["hubURL"] = base
        config["hubWatchKey"] = pushKey
        var settings = HubClient.currentClientSettings()
        settings[WatchWidgetPush.clientSettingKey] = nil
        settings[clientSettingKey] = nil
        settings[criticalAlarmsKey] = nil
        settings[HubCriticalAlerts.allowedKey] = nil
        // The meal reminders are the iPhone's to tell the hub of: a copy on the watch would go stale.
        settings[MealCountdown.clientSettingKey] = nil
        settings[MealReminderSharing.setKey] = nil
        settings[MealReminderSharing.hiddenKey] = nil
        settings[MealReminderSharing.alarmsKey] = nil
        settings[CGMCalibrationSharing.key] = nil
        if JSONSerialization.isValidJSONObject(settings), let data = try? JSONSerialization.data(withJSONObject: settings) {
            config["hubClientSettings"] = data
        }
        if let device = linkedWatch {
            config["hubWatchDeviceID"] = device.deviceID.uuidString
        }
        if let owner { config["hubWatchOwner"] = owner }
        Task { @MainActor in await refreshOwner() }
    }

    private static let ownerKey = "watchHubOwner"
    private static let ownerCheckedKey = "watchHubOwnerCheckedAt"

    /// Whose the watch is, as this phone's name on the hub says ("Dad" of "Dad’s iPhone 17 Pro"), so
    /// the watch names itself after them there: "Dad’s Apple Watch Ultra 3".
    static var owner: String? {
        UserDefaults.standard.string(forKey: ownerKey)
    }

    /// Looks up this phone's name on the hub, at most hourly unless `force`, and sends the watch its
    /// config again when the owner it gives changed.
    @MainActor static func refreshOwner(force: Bool = false) async {
        let defaults = UserDefaults.standard
        guard offered, force || Date().timeIntervalSince1970 - defaults.double(forKey: ownerCheckedKey) > 3600 else { return }
        defaults.set(Date().timeIntervalSince1970, forKey: ownerCheckedKey)
        guard let status = try? await HubClient.shared.status() else { return }
        let found = owner(ofDeviceName: status.device.name)
        guard found != owner else { return }
        if let found { defaults.set(found, forKey: ownerKey) } else { defaults.removeObject(forKey: ownerKey) }
        PhoneSessionManager.shared.sendConfig()
    }

    /// The person a phone's name on the hub says it is: what comes before "’s" ("Dad" of "Dad’s
    /// iPhone 17 Pro"), else before "iPhone" or "iPad" ("User" of "User iPhone"), else the whole name
    /// ("User"); nil for a name that is only the device ("iPhone").
    static func owner(ofDeviceName name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cut = ["’s", "'s", " iPhone", " iPad"].compactMap { trimmed.range(of: $0)?.lowerBound }.min()
        let owner = (cut.map { String(trimmed[..<$0]) } ?? trimmed).trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = owner.lowercased()
        guard !owner.isEmpty, !lower.hasPrefix("iphone"), !lower.hasPrefix("ipad"), lower != "device" else { return nil }
        return owner
    }

    /// Keeps the device the watch says it is; empty once it left. Returns whether it changed.
    /// The client settings take it to the hub, as they upload any change.
    @discardableResult
    static func save(_ info: [String: Any]) -> Bool {
        let device = (info["deviceID"] as? String).flatMap(UUID.init(uuidString:)).flatMap { id in
            (info["hubURL"] as? String).map { WatchDevice(deviceID: id, hubURL: $0) }
        }
        guard device != watchDevice else { return false }
        if let device, let data = try? JSONEncoder().encode(device) {
            UserDefaults.standard.set(data, forKey: storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: storageKey)
        }
        LogManager.shared.log(category: .hub, message: device == nil
            ? "The watch left LF Hub"
            : "The watch joined LF Hub as its own device")
        return true
    }

    @MainActor private static var lastInviteAt = Date.distantPast

    /// The answer to the watch's request for an invite: a new one from this phone, whatever its
    /// role, or in words why not. Empty when one was made moments ago.
    @MainActor static func invite() async -> [String: Any] {
        guard offered else {
            return [WatchHubMessage.invite: ["error": "The iPhone is not connected to a hub that sends alarms to the watch."]]
        }
        guard Date().timeIntervalSince(lastInviteAt) > 20 else { return [:] }
        lastInviteAt = Date()
        await refreshOwner(force: true)
        do {
            let invite = try await watchInvite()
            LogManager.shared.log(category: .hub, message: "Made an invite for the watch")
            return [WatchHubMessage.invite: ["hubURL": invite.hubURL, "code": invite.code]]
        } catch {
            LogManager.shared.log(category: .hub, message: "Invite for the watch failed: \(error.localizedDescription)")
            return [WatchHubMessage.invite: ["error": HubClient.userMessage(for: error)]]
        }
    }

    /// A new invite for the watch (POST /v1/device/watch-invite): one use, within ten minutes, at the
    /// hub's watch join, which makes the watch a member device.
    private static func watchInvite() async throws -> HubClient.Invite {
        let key = HubClient.shared.deviceKey.value
        guard !key.isEmpty else { throw HubClient.HubError.notConnected }
        let base = try HubClient.hubBase(Storage.shared.hubURL.value)
        guard let url = URL(string: base + "/v1/device/watch-invite") else { throw HubClient.HubError.invalidURL }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ..< 300).contains(code) else {
            let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String
            throw HubClient.HubError.http(code, detail ?? HTTPURLResponse.localizedString(forStatusCode: code))
        }
        let made = try HubClient.decoder.decode(HubClient.InviteResponse.self, from: data)
        guard let invite = HubClient.Invite(hubURL: base, code: made.code) else { throw HubClient.HubError.invalidURL }
        return invite
    }

    /// Sends the watch an answer when it is next in reach.
    static func sendToWatch(_ message: [String: Any]) {
        guard !message.isEmpty, WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled
        else { return }
        WCSession.default.transferUserInfo(message)
    }

    /// Snooze or Acknowledge tapped on the watch for one of the hub's alarms: keeps the snooze
    /// here, as tapping it on this phone does, and stops the alarm while it is still the current
    /// one. The hub has handled it already if the watch reached it.
    @MainActor static func handledOnWatch(_ info: [String: Any]) {
        guard let alarmID = (info["alarmID"] as? String).flatMap(UUID.init(uuidString:)),
              let seconds = (info["at"] as? NSNumber)?.doubleValue
        else { return }
        let at = Date(timeIntervalSince1970: seconds)
        let snooze = info["snooze"] as? Bool ?? false
        // One of the alarm's own snoozes carries its length; Snooze alone is the Default Snooze.
        let units = (info["units"] as? NSNumber)?.intValue
        var alarms = Storage.shared.alarms.value
        if snooze, let index = alarms.firstIndex(where: { $0.id == alarmID }) {
            let alarm = alarms[index]
            let length = units.map { min($0, alarm.type.snoozeRange.upperBound) } ?? alarm.snoozeDuration
            let until = at.addingTimeInterval(Double(length) * alarm.type.snoozeTimeUnit.seconds)
            if until > Date(), until > (alarm.snoozedUntil ?? .distantPast) {
                alarms[index].snoozedUntil = until
                Storage.shared.alarms.value = alarms
            }
        }
        LogManager.shared.log(category: .hub, message: "Alarm \(alarmID.uuidString.prefix(8)) \(snooze ? "snoozed" : "acknowledged") on the watch")
        if Observable.shared.currentAlarm.value == alarmID, Date().timeIntervalSince(at) < 5 * 60 {
            Observable.shared.alarmSoundPlaying.value = false
            AlarmManager.shared.stopAlarm(reportToHub: true)
        }
    }
}
