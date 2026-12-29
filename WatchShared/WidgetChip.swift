// LoopFollow
// WidgetChip.swift

import Foundation

/// One of the chips along the bottom of the watch face's large complication. The watch app
/// works them out and the complication draws them.
struct WidgetChip: Codable, Hashable {
    /// The Live Activity grid slot it shows, by its stored name.
    let slot: String
    let label: String
    let value: String
}

/// One step of the profile's basal schedule: from this time of day, in seconds, at this rate.
struct WidgetBasalStep: Codable, Hashable {
    let seconds: Double
    let rate: Double
}
