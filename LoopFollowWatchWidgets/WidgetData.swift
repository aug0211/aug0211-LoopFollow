// LoopFollow
// WidgetData.swift

import Foundation

struct WidgetBGPoint: Codable, Hashable {
    let value: Int // mg/dL
    let timestamp: Date
}

struct WidgetData: Codable {
    let bgValue: Int // current BG in mg/dL
    let direction: String // trend arrow
    let delta: Int? // signed delta from previous reading
    let bgTimestamp: Date // when the current BG was recorded
    let iob: Double?
    let cob: Double?
    let basalRate: Double? // current enacted rate
    let scheduledBasal: Double? // profile-based rate
    let history: [WidgetBGPoint] // last ~3 hours
    let units: String // "mg/dL" or "mmol/L"
    let updatedAt: Date // when this snapshot was written
    /// The chips, as the watch app last worked them out; nil from before there were any.
    var chips: [WidgetChip]? = nil
    /// When the chips' values were read.
    var chipsAt: Date? = nil
    /// The profile's basal schedule and its time zone's seconds from UTC, for the scheduled rate
    /// at the time the complication draws.
    var basalSchedule: [WidgetBasalStep]? = nil
    var profileUTCOffset: Int? = nil

    private static let storageKey = "widgetData"

    /// App Group shared between the watch app and widget extension.
    /// Both targets must have this App Group in their entitlements.
    static let appGroupID = AppGroupID.current()

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.sharedDefaults.set(data, forKey: Self.storageKey)
    }

    static func load() -> WidgetData? {
        guard let data = sharedDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(WidgetData.self, from: data)
        else { return nil }
        return decoded
    }
}
