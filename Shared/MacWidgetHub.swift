// LoopFollow
// MacWidgetHub.swift

// Fork-only: what a Mac's BG widget reads LF Hub with while LoopFollow is closed on that Mac: the hub's
// address and the Mac's widget token (GET /v1/device/widgettoken). The token reads the widget's data
// (GET /v1/widget) and nothing else; the device key stays in the app's Keychain. The Mac app keeps them
// in the App Group while it is a device of a hub (HubClient); the widget reads them (MacWidgetFetch).

#if os(iOS)
    import Foundation

    enum MacWidgetHub {
        struct Access: Codable, Equatable {
            let hubURL: String
            let token: String
        }

        /// The header the widget sends its token in.
        static let tokenHeader = "X-LFHub-Widget"

        private static let key = "la.mac.widgetHub"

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
    }
#endif
