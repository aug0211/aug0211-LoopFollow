// LoopFollow
// WatchWidgetPush.swift

import Foundation

/// The BG complication's WidgetKit push token (watchOS 26 and later). The widget extension keeps
/// it in the App Group, the watch app sends it to the iPhone, and the iPhone uploads it to
/// LoopFollow Hub, which pushes the complication a reload when Nightscout has a new reading.
struct WatchWidgetPush: Codable, Equatable {
    /// The push token, as hex.
    var token: String
    /// The BG complication is on a watch face, so a push has something to reload.
    var active: Bool
    /// The watch app's bundle ID. With ".push-type.widgets" it is the push topic Apple names.
    var appBundleId: String?
    /// The widget extension's bundle ID, which the hub tries when the watch app's is refused.
    var widgetBundleId: String?
    /// When watchOS gave the complication this token, as the widget extension saved it; shown on
    /// the watch's status page. It does not travel to the iPhone or the hub.
    var savedAt: Date? = nil

    /// The client setting LoopFollow Hub reads the token from.
    static let clientSettingKey = "lfWatchWidgetPush"
    /// The key the token travels under from the watch to the iPhone.
    static let userInfoKey = "widgetPush"

    private static let appGroupKey = "watchWidgetPush"

    private static var appGroup: UserDefaults? {
        UserDefaults(suiteName: AppGroupID.current())
    }

    /// The token as the widget extension last saved it.
    static func loadFromAppGroup() -> WatchWidgetPush? {
        guard let data = appGroup?.data(forKey: appGroupKey) else { return nil }
        return try? JSONDecoder().decode(WatchWidgetPush.self, from: data)
    }

    func saveToAppGroup() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.appGroup?.set(data, forKey: Self.appGroupKey)
    }

    /// As it travels to the iPhone, and as LoopFollow Hub reads it: the token and the bundle IDs
    /// the hub makes the push topic from.
    var dictionary: [String: Any] {
        var values: [String: Any] = ["token": token, "active": active]
        if let appBundleId { values["appBundleId"] = appBundleId }
        if let widgetBundleId { values["widgetBundleId"] = widgetBundleId }
        return values
    }
}

extension WatchWidgetPush {
    init?(dictionary: [String: Any]) {
        guard let token = dictionary["token"] as? String, !token.isEmpty else { return nil }
        self.init(
            token: token,
            active: dictionary["active"] as? Bool ?? true,
            appBundleId: dictionary["appBundleId"] as? String,
            widgetBundleId: dictionary["widgetBundleId"] as? String
        )
    }
}

/// Fork: what the BG complication's code did, kept in the App Group for the watch's status page:
/// when watchOS last ran its timeline and how often, when its push setup was last switched on and
/// on which watchOS, and how often watchOS delivered it a push token and for which widgets. It shows
/// where a complication that never gets a push token stops.
enum ComplicationDiagnostics {
    struct State: Codable {
        var timelineAt: Date?
        var timelines: Int = 0
        var pushSetUpAt: Date?
        var system: String?
        var tokenCalls: Int = 0
        var tokenKinds: [String] = []
    }

    private static let key = "complicationDiagnostics"

    private static var appGroup: UserDefaults? {
        UserDefaults(suiteName: AppGroupID.current())
    }

    static func load() -> State {
        appGroup?.data(forKey: key).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    static func update(_ change: (inout State) -> Void) {
        var state = load()
        change(&state)
        if let data = try? JSONEncoder().encode(state) { appGroup?.set(data, forKey: key) }
    }
}
