// LoopFollow
// WatchHubLink.swift

import Foundation
import WatchConnectivity

/// The iPhone's side of the watch as its own LF Hub device (WatchHub on the watch): it makes
/// the watch's invite, keeps which device the watch is and names it to the hub in the client
/// settings, so the hub sends the watch this phone's alarms, and keeps a snooze tapped on the
/// watch.
enum WatchHubLink {
    /// The watch's device at a hub, as the watch last said.
    struct WatchDevice: Codable, Equatable {
        var deviceID: UUID
        var hubURL: String
    }

    /// The client setting the hub reads the watch's device from.
    static let clientSettingKey = "lfWatchDevice"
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

    /// This phone is connected to a hub that sends a phone's alarms to the watch it names.
    static var offered: Bool {
        HubClient.shared.isConnected && HubClient.shared.offers(WatchHubMessage.hubFeature)
    }

    /// The watch's part of the config: the hub, whether this phone can make the watch's invite,
    /// the client settings the watch's device uploads as its own, and the device this phone
    /// knows the watch as. Left out before the first unlock, while the hub settings read empty.
    static func addConfig(to config: inout [String: Any]) {
        guard StorageReadiness.ready.value else { return }
        guard offered, let base = try? HubClient.hubBase(Storage.shared.hubURL.value) else {
            config["hubURL"] = ""
            return
        }
        config["hubURL"] = base
        config["hubAdmin"] = HubClient.shared.isAdmin
        var settings = HubClient.currentClientSettings()
        settings[WatchWidgetPush.clientSettingKey] = nil
        settings[clientSettingKey] = nil
        if JSONSerialization.isValidJSONObject(settings), let data = try? JSONSerialization.data(withJSONObject: settings) {
            config["hubClientSettings"] = data
        }
        if let device = linkedWatch {
            config["hubWatchDeviceID"] = device.deviceID.uuidString
        }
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

    /// The answer to the watch's request for an invite: a new one from an admin phone, or in
    /// words why not. Empty when one was made moments ago.
    @MainActor static func invite() async -> [String: Any] {
        guard offered else {
            return [WatchHubMessage.invite: ["error": "The iPhone is not connected to a hub that sends alarms to the watch."]]
        }
        guard HubClient.shared.isAdmin else {
            return [WatchHubMessage.invite: ["error": "Only an admin iPhone can make the watch's invite."]]
        }
        guard Date().timeIntervalSince(lastInviteAt) > 20 else { return [:] }
        lastInviteAt = Date()
        do {
            let made = try await HubClient.shared.createInvite()
            LogManager.shared.log(category: .hub, message: "Made an invite for the watch")
            return [WatchHubMessage.invite: ["hubURL": made.invite.hubURL, "code": made.invite.code]]
        } catch {
            LogManager.shared.log(category: .hub, message: "Invite for the watch failed: \(error.localizedDescription)")
            return [WatchHubMessage.invite: ["error": HubClient.userMessage(for: error)]]
        }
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
        var alarms = Storage.shared.alarms.value
        if snooze, let index = alarms.firstIndex(where: { $0.id == alarmID }) {
            let alarm = alarms[index]
            let until = at.addingTimeInterval(Double(alarm.snoozeDuration) * alarm.type.snoozeTimeUnit.seconds)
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
