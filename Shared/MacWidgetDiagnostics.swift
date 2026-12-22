// LoopFollow
// MacWidgetDiagnostics.swift

// Fork-only: what a Mac's BG widget did, kept in the App Group by the widget (its build, its reloads,
// its fetches from LF Hub and how they ended, its push token calls) and relayed by the Mac app to the
// hub's log (POST /v1/device/widgetreport), to see why a widget does not update. It holds no token.

#if os(iOS)
    import Foundation

    struct MacWidgetDiagnostics: Codable, Equatable {
        /// The widget's build number (CFBundleVersion), to see which build macOS runs.
        var build: String?
        var timelines: Int = 0
        var timelineAt: Date?
        var fetches: Int = 0
        var fetchAt: Date?
        /// How the last fetch ended: "ok", "no access", "http 401", "error <domain> <code>", ...
        var fetch: String?
        var pushCalls: Int = 0
        var pushAt: Date?
        var pushKinds: [String] = []
        /// The last time a widget process ended itself for a newer build (MacWidgetReplaced).
        var ended: String?
        var endedAt: Date?

        private static let key = "la.mac.widgetDiagnostics"

        private static var defaults: UserDefaults? {
            UserDefaults(suiteName: AppGroupID.current())
        }

        static func load() -> MacWidgetDiagnostics? {
            guard let data = defaults?.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(MacWidgetDiagnostics.self, from: data)
        }

        /// The widget records what it did.
        static func update(_ change: (inout MacWidgetDiagnostics) -> Void) {
            var state = load() ?? MacWidgetDiagnostics()
            state.build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            change(&state)
            guard let data = try? JSONEncoder().encode(state) else { return }
            defaults?.set(data, forKey: key)
        }

        /// As the hub's log shows it: times as ISO 8601.
        var report: [String: Any] {
            let iso = ISO8601DateFormatter()
            var values: [String: Any] = ["timelines": timelines, "fetches": fetches, "pushCalls": pushCalls]
            if let build { values["build"] = build }
            if let timelineAt { values["timelineAt"] = iso.string(from: timelineAt) }
            if let fetchAt { values["fetchAt"] = iso.string(from: fetchAt) }
            if let fetch { values["fetch"] = fetch }
            if let pushAt { values["pushAt"] = iso.string(from: pushAt) }
            if !pushKinds.isEmpty { values["pushKinds"] = pushKinds }
            if let ended { values["ended"] = ended }
            if let endedAt { values["endedAt"] = iso.string(from: endedAt) }
            return values
        }
    }
#endif
