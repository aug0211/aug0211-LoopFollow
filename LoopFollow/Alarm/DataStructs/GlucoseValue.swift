// LoopFollow
// GlucoseValue.swift

import Foundation

// Make use of this more clean glucose struct in more places
struct GlucoseValue: Codable {
    let sgv: Int
    let date: Date
    /// Fork: the raw CGM reading when sgv is Trio's smoothed value; nil when unknown, as from Dexcom Share.
    var rawSgv: Int?
}
