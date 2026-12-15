// LoopFollow
// WatchWidgetPush+Phone.swift

import Foundation

/// The iPhone's side of the watch complication's push token: it keeps what its watch sent and
/// uploads it to LoopFollow Hub with the client settings.
extension WatchWidgetPush {
    private static let phoneKey = "watchWidgetPush"

    /// The token this iPhone's watch last sent.
    static var fromWatch: WatchWidgetPush? {
        guard let data = UserDefaults.standard.data(forKey: phoneKey) else { return nil }
        return try? JSONDecoder().decode(WatchWidgetPush.self, from: data)
    }

    /// Keeps the token the watch sent. Returns whether it changed. A change reaches the hub with
    /// the client settings, which upload whenever they change.
    @discardableResult
    func saveFromWatch() -> Bool {
        guard self != Self.fromWatch, let data = try? JSONEncoder().encode(self) else { return false }
        UserDefaults.standard.set(data, forKey: Self.phoneKey)
        return true
    }

    /// For HubClient.currentClientSettings(): the watch's own hub device while it has one, which
    /// uploads the token itself and gets this phone's alarms, with the alarms that are critical
    /// alerts here; otherwise the token, while the complication is on a watch face.
    static func addClientSetting(to settings: inout [String: Any]) {
        if let watch = WatchHubLink.linkedWatch {
            settings[WatchHubLink.clientSettingKey] = watch.deviceID.uuidString.lowercased()
            settings[WatchHubLink.criticalAlarmsKey] = CriticalAlarms.criticalIDs
            return
        }
        guard let push = fromWatch, push.active else { return }
        settings[clientSettingKey] = push.dictionary
    }

    /// The hub has this watch's token to push the complication with, so the watch can leave its
    /// own reloads as the fallback.
    static var hubPushes: Bool {
        HubClient.shared.isConnected && fromWatch?.active == true
    }
}
