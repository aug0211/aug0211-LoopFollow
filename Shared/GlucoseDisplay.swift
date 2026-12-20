// LoopFollow
// GlucoseDisplay.swift

// Fork: compiled into every target that shows a reading: the app, the Live Activity, the watch app,
// its complications and the notification extensions.

import Foundation

/// Fork: how a reading reads wherever LoopFollow shows one, as on the main screen: LOW at or below
/// the sensor's floor, HIGH at or above its ceiling, otherwise the number. Trio records a reading below
/// range as 40, and Dexcom shows LOW below 40, so 40 itself reads LOW.
enum GlucoseDisplay {
    /// The main screen's `globalVariables.minDisplayGlucose`.
    static let lowAtOrBelow = 40
    /// The main screen's `globalVariables.maxDisplayGlucose`.
    static let highAtOrAbove = 400

    /// "LOW" or "HIGH" for a reading out of the range shown, in mg/dL; nil for one shown as its number,
    /// and for none (0 or less).
    static func outOfRange(_ mgdl: Double) -> String? {
        guard mgdl.isFinite, mgdl > 0 else { return nil }
        let rounded = Int(mgdl.rounded())
        if rounded <= lowAtOrBelow { return "LOW" }
        if rounded >= highAtOrAbove { return "HIGH" }
        return nil
    }

    static func outOfRange(_ mgdl: Int) -> String? { outOfRange(Double(mgdl)) }
}
