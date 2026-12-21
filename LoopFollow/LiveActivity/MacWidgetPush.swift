// LoopFollow
// MacWidgetPush.swift

// Fork-only: a Mac uploads its BG widget's WidgetKit push token (MacWidgetHub.push, which the widget
// keeps) with its client settings, under the setting LF Hub reads a watch complication's token from
// (WatchWidgetPush), so the hub pushes the widget a reload on each new reading.

import Foundation

extension MacWidgetHub {
    /// For HubClient.currentClientSettings(): the widget's token while it is on the desktop, with the
    /// app's bundle ID, which with ".push-type.widgets" is the push topic, and the widget's.
    static func addPushClientSetting(to settings: inout [String: Any]) {
        #if targetEnvironment(macCatalyst)
            guard let push, push.active else { return }
            var values: [String: Any] = ["token": push.token, "active": true]
            if let app = Bundle.main.bundleIdentifier { values["appBundleId"] = app }
            if let widget = push.widgetBundleId { values["widgetBundleId"] = widget }
            settings[WatchWidgetPush.clientSettingKey] = values
        #endif
    }
}
