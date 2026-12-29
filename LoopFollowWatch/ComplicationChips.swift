// LoopFollow
// ComplicationChips.swift

import Foundation

/// The values in the chips along the bottom of the watch face's large complication: the first
/// three of the iPhone's Grid Slots - Live Activity, filled from what the watch itself has read.
/// The slots arrive by their names, as the iPhone stores them.
enum ComplicationChips {
    /// What the complication shows until the iPhone has said: its own first three slots' defaults.
    static let defaultSlots = ["iob", "cob", "basal"]

    /// Everything a chip's value can come from.
    struct Source {
        var units = "mg/dL"
        var delta: Int?
        var status: LoopStatus?
        var recommendedBolus: Double?
        var scheduledBasal: Double?
        var pumpReservoir: Double?
        var pumpBattery: Int?
        var uploaderBattery: Int?
        var sensorChange: Date?
        var cannulaChange: Date?
        var insulinChange: Date?
        var carbsToday: Double?
        var profileName: String?
        var now = Date()
    }

    static func make(slots: [String], from source: Source) -> [WidgetChip] {
        slots.prefix(3).compactMap { slot in
            guard let label = label(slot) else { return nil }
            return WidgetChip(slot: slot, label: label, value: value(slot, source) ?? "\u{2013}")
        }
    }

    /// The chip's heading; nil for an empty slot, or one this build does not know.
    static func label(_ slot: String) -> String? {
        switch slot {
        case "delta": "DELTA"
        case "projectedBG": "PROJ"
        case "minMax": "MIN/MAX"
        case "iob": "IOB"
        case "cob": "COB"
        case "recBolus": "REC"
        case "autosens": "SENS"
        case "tdd": "TDD"
        case "basal": "BASAL"
        case "pump": "PUMP"
        case "pumpBattery": "PUMP %"
        case "battery": "BAT"
        case "target": "TARGET"
        case "isf": "ISF"
        case "carbRatio": "CR"
        case "sage": "SAGE"
        case "cage": "CAGE"
        case "iage": "IAGE"
        case "carbsToday": "CARBS"
        case "override": "OVRD"
        case "profile": "PROF"
        default: nil
        }
    }

    static func value(_ slot: String, _ s: Source) -> String? {
        let status = s.status
        switch slot {
        case "delta":
            guard let delta = s.delta else { return nil }
            if s.units == "mmol/L" { return String(format: "%+.1f", Double(delta) * 0.0555) }
            return String(format: "%+d", delta)
        case "projectedBG":
            return status?.eventualBG.map { glucose($0, s.units) }
        case "minMax":
            guard let low = status?.minPredBG, let high = status?.maxPredBG else { return nil }
            return glucose(low, s.units) + "/" + glucose(high, s.units)
        case "iob":
            return status?.iob.map { String(format: "%.1fU", $0) }
        case "cob":
            return status?.cob.map { "\(Int($0.rounded()))g" }
        case "recBolus":
            return s.recommendedBolus.map { String(format: "%.2fU", $0) }
        case "autosens":
            return status?.autosensRatio.map { String(format: "%.0f%%", $0 * 100) }
        case "tdd":
            return status?.tdd.map { String(format: "%.1fU", $0) }
        case "basal":
            return (status?.basalRate ?? s.scheduledBasal).map { String(format: "%.2f", $0) }
        case "pump":
            return s.pumpReservoir.map { "\(Int($0.rounded()))U" }
        case "pumpBattery":
            return s.pumpBattery.map { "\($0)%" }
        case "battery":
            return s.uploaderBattery.map { "\($0)%" }
        case "target":
            return status?.currentTarget.map { glucose($0, s.units) }
        case "isf":
            return status?.isf.map { glucose($0, s.units) }
        case "carbRatio":
            return status?.carbRatio.map { String(format: "%.0fg", $0) }
        case "sage":
            return s.sensorChange.map { age(since: $0, now: s.now) }
        case "cage":
            return s.cannulaChange.map { age(since: $0, now: s.now) }
        case "iage":
            return s.insulinChange.map { age(since: $0, now: s.now) }
        case "carbsToday":
            return s.carbsToday.map { "\(Int($0.rounded()))g" }
        case "override":
            return status?.overrideActive == true ? status?.overrideText : nil
        case "profile":
            return s.profileName
        default:
            return nil
        }
    }

    private static func glucose(_ mgdl: Double, _ units: String) -> String {
        units == "mmol/L" ? String(format: "%.1f", mgdl * 0.0555) : "\(Int(mgdl.rounded()))"
    }

    /// "2d 5h", or "5h" within the first day.
    static func age(since date: Date, now: Date) -> String {
        let hours = max(0, Int(now.timeIntervalSince(date) / 3600))
        return hours >= 24 ? "\(hours / 24)d \(hours % 24)h" : "\(hours)h"
    }
}
