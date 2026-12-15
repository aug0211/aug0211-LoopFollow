// LoopFollow
// HubCriticalAlerts.swift

// Fork-only: what LF Hub needs to send the alarms set to Critical Alert as critical
// alerts. HubClient.swift only calls in here, so upstream changes there merge cleanly.

import Foundation

/// Tells LF Hub, with the client settings, which alarms this phone sounds as critical alerts
/// (`lfCriticalAlarms`) and whether iOS lets LoopFollow deliver critical alerts
/// (`lfCriticalAllowed`). The hub sends those alarms as critical alerts with the iOS critical
/// alert sound, so they come through the silent switch and Focus even when the notification
/// service extension does not get to them. A change to either reaches the hub with the next
/// client settings upload, which any change in the app's defaults starts.
enum HubCriticalAlerts {
    /// The client setting that says whether iOS lets LoopFollow deliver critical alerts.
    static let allowedKey = "lfCriticalAllowed"

    /// Where the permission iOS last reported is kept.
    private static let storeKey = "hubCriticalAlertsAllowed"

    /// For HubClient.currentClientSettings(): both settings, with or without a linked watch.
    static func addClientSettings(to settings: inout [String: Any]) {
        settings[WatchHubLink.criticalAlarmsKey] = CriticalAlarms.criticalIDs
        settings[allowedKey] = UserDefaults.standard.bool(forKey: storeKey)
    }

    /// Keeps whether iOS lets LoopFollow deliver critical alerts, read with the notification
    /// permission; a change is logged and goes to the hub with the client settings.
    @MainActor
    static func note(allowed: Bool) {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: storeKey) as? Bool != allowed else { return }
        defaults.set(allowed, forKey: storeKey)
        LogManager.shared.log(category: .hub,
                              message: "Critical alerts for LoopFollow \(allowed ? "allowed" : "not allowed")")
    }
}
