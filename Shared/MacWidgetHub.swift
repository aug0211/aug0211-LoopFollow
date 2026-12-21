// LoopFollow
// MacWidgetHub.swift

// Fork-only: what a Mac's BG widget reads LF Hub with while LoopFollow is closed on that Mac: the hub's
// address and the Mac's widget token (GET /v1/device/widgettoken). The token reads the widget's data
// (GET /v1/widget) and nothing else; the device key stays in the app's Keychain. The Mac app keeps them
// in the App Group while it is a device of a hub (HubClient); the widget reads them (MacWidgetFetch).
// The other way, the widget keeps its WidgetKit push token here (MacBGWidgetPushHandler), and the
// app uploads it, so LF Hub pushes the widget a reload on each new reading.

#if os(iOS)
    import Foundation

    enum MacWidgetHub {
        struct Access: Codable, Equatable {
            let hubURL: String
            let token: String
        }

        /// The widget's WidgetKit push token (macOS 26 and later), as hex; `active` while the widget
        /// is on the desktop, so a push has something to reload.
        struct Push: Codable, Equatable {
            let token: String
            let active: Bool
            let widgetBundleId: String?
        }

        /// The header the widget sends its token in.
        static let tokenHeader = "X-LFHub-Widget"

        private static let key = "la.mac.widgetHub"
        private static let pushKey = "la.mac.widgetPush"

        private static var defaults: UserDefaults? {
            UserDefaults(suiteName: AppGroupID.current())
        }

        /// The hub's address and the widget token; nil while the Mac is no device of a hub.
        static var access: Access? {
            get {
                guard let data = defaults?.data(forKey: key) else { return nil }
                return try? JSONDecoder().decode(Access.self, from: data)
            }
            set {
                if let newValue, let data = try? JSONEncoder().encode(newValue) {
                    defaults?.set(data, forKey: key)
                } else {
                    defaults?.removeObject(forKey: key)
                }
            }
        }

        /// The widget's push token, as the widget last kept it.
        static var push: Push? {
            get {
                guard let data = defaults?.data(forKey: pushKey) else { return nil }
                return try? JSONDecoder().decode(Push.self, from: data)
            }
            set {
                if let newValue, let data = try? JSONEncoder().encode(newValue) {
                    defaults?.set(data, forKey: pushKey)
                } else {
                    defaults?.removeObject(forKey: pushKey)
                }
            }
        }
    }
#endif
