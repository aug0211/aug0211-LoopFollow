// LoopFollow
// ComplicationChips.swift

import Foundation

/// The values in the chips along the bottom of the watch face's large complication: the first
/// three of the iPhone's Grid Slots - Live Activity. The slots arrive by their names, as the
/// iPhone stores them. The watch app fills every one from what it has read; between its runs
/// the complication reads the loop's newest status itself and brings the values that change
/// with each loop cycle up to date.
enum ComplicationChips {
    /// What the complication shows until the iPhone has said: its own first three slots' defaults.
    static let defaultSlots = ["iob", "cob", "basal"]

    /// Everything a chip's value can come from. What is nil is not known to whoever filled it.
    struct Source {
        var units = "mg/dL"
        var delta: Int?
        var iob: Double?
        var cob: Double?
        /// As the iPhone shows it: the scheduled rate, and the temp basal after it while one runs.
        var basalText: String?
        var recommendedBolus: Double?
        var autosens: Double?
        var tdd: Double?
        var eventualBG: Double?
        var minPredBG: Double?
        var maxPredBG: Double?
        var target: Double?
        var isf: Double?
        var carbRatio: Double?
        var overrideText: String?
        var pumpReservoir: Double?
        var pumpBattery: Int?
        var uploaderBattery: Int?
        var sensorChange: Date?
        var cannulaChange: Date?
        var insulinChange: Date?
        var carbsToday: Double?
        var profileName: String?
        /// When the loop made the status the values are from.
        var statusAt: Date?
        var now = Date()
    }

    /// The slots the complication can read for itself from the loop's newest status, with each
    /// reading. Only these show: a value it could not bring up to date would go on showing as
    /// it was when the watch app last ran, beside a fresh reading. Left out are the sensor,
    /// cannula and insulin ages, carbs today, the profile and the override.
    static let directSlots: Set<String> = [
        "delta", "projectedBG", "minMax", "iob", "cob", "recBolus", "autosens", "tdd", "basal",
        "pump", "pumpBattery", "battery", "target", "isf", "carbRatio",
    ]

    static func make(slots: [String], from source: Source) -> [WidgetChip] {
        slots.prefix(3).compactMap { slot in
            guard directSlots.contains(slot), let label = label(slot) else { return nil }
            return WidgetChip(slot: slot, label: label, value: value(slot, source) ?? "\u{2013}")
        }
    }

    /// The same chips with every value `source` knows brought up to date; the rest are kept.
    static func refreshed(_ chips: [WidgetChip], from source: Source) -> [WidgetChip] {
        chips.map { chip in
            guard let value = value(chip.slot, source) else { return chip }
            return WidgetChip(slot: chip.slot, label: chip.label, value: value)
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
        switch slot {
        case "delta":
            guard let delta = s.delta else { return nil }
            if s.units == "mmol/L" { return String(format: "%+.1f", Double(delta) * 0.0555) }
            return String(format: "%+d", delta)
        case "projectedBG":
            return s.eventualBG.map { glucose($0, s.units) }
        case "minMax":
            guard let low = s.minPredBG, let high = s.maxPredBG else { return nil }
            return glucose(low, s.units) + "/" + glucose(high, s.units)
        case "iob":
            return s.iob.map { String(format: "%.1fU", $0) }
        case "cob":
            return s.cob.map { "\(Int($0.rounded()))g" }
        case "recBolus":
            return s.recommendedBolus.map { String(format: "%.2fU", $0) }
        case "autosens":
            return s.autosens.map { String(format: "%.0f%%", $0 * 100) }
        case "tdd":
            return s.tdd.map { String(format: "%.1fU", $0) }
        case "basal":
            return s.basalText
        case "pump":
            return s.pumpReservoir.map { "\(Int($0.rounded()))U" }
        case "pumpBattery":
            return s.pumpBattery.map { "\($0)%" }
        case "battery":
            return s.uploaderBattery.map { "\($0)%" }
        case "target":
            return s.target.map { glucose($0, s.units) }
        case "isf":
            return s.isf.map { glucose($0, s.units) }
        case "carbRatio":
            return s.carbRatio.map { String(format: "%.0fg", $0) }
        case "sage":
            return s.sensorChange.map { age(since: $0, now: s.now) }
        case "cage":
            return s.cannulaChange.map { age(since: $0, now: s.now) }
        case "iage":
            return s.insulinChange.map { age(since: $0, now: s.now) }
        case "carbsToday":
            return s.carbsToday.map { "\(Int($0.rounded()))g" }
        case "override":
            return s.overrideText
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

    // MARK: - Basal

    /// "0.85", or ".85→.15" while a temp basal other than the scheduled rate runs: the pair
    /// without the zeros before the points, to fit the chip at a readable size.
    static func basalText(scheduled: Double?, temp: Double?) -> String? {
        guard let scheduled else { return temp.map { String(format: "%.2f", $0) } }
        guard let temp, abs(temp - scheduled) >= 0.005 else { return String(format: "%.2f", scheduled) }
        return short(scheduled) + "\u{2192}" + short(temp)
    }

    /// Two decimals, a rate under 1 without its leading zero: ".85", "1.20", ".00".
    private static func short(_ rate: Double) -> String {
        let text = String(format: "%.2f", rate)
        return text.hasPrefix("0.") ? String(text.dropFirst()) : text
    }

    /// The profile's rate at a time: the last step at or before the time of day, and before the
    /// first step the last one, which runs on past midnight.
    static func scheduledBasal(_ steps: [WidgetBasalStep], utcOffset: Int, at date: Date) -> Double? {
        guard !steps.isEmpty else { return nil }
        let day = 86400.0
        var seconds = (date.timeIntervalSince1970 + Double(utcOffset)).truncatingRemainder(dividingBy: day)
        if seconds < 0 { seconds += day }
        let sorted = steps.sorted { $0.seconds < $1.seconds }
        return (sorted.last { $0.seconds <= seconds } ?? sorted[sorted.count - 1]).rate
    }

    // MARK: - The loop's status

    /// What a Nightscout devicestatus record says of the values that change with each loop
    /// cycle, for Loop and for Trio and OpenAPS. Nil when the record is no loop status.
    static func source(deviceStatus entry: [String: Any], units: String, delta: Int?, scheduledBasal: Double?, now: Date = Date()) -> Source? {
        var s = Source(units: units, delta: delta, now: now)
        s.pumpReservoir = (entry["pump"] as? [String: Any])?["reservoir"] as? Double
        if let battery = (entry["uploader"] as? [String: Any])?["battery"] as? Double {
            s.uploaderBattery = Int(battery)
        }
        let pumpBattery = (entry["pump"] as? [String: Any])?["battery"]
        if let percent = (pumpBattery as? [String: Any])?["percent"] as? Double ?? pumpBattery as? Double {
            s.pumpBattery = Int(percent)
        }
        var enacted: [String: Any]?
        if let loop = entry["loop"] as? [String: Any] {
            s.iob = (loop["iob"] as? [String: Any])?["iob"] as? Double
            s.cob = (loop["cob"] as? [String: Any])?["cob"] as? Double
            s.recommendedBolus = loop["recommendedBolus"] as? Double
            if let values = (loop["predicted"] as? [String: Any])?["values"] as? [Double] {
                s.minPredBG = values.min()
                s.maxPredBG = values.max()
                s.eventualBG = values.last
            }
            enacted = loop["enacted"] as? [String: Any]
            s.statusAt = date(loop["timestamp"])
        } else if let openaps = entry["openaps"] as? [String: Any] {
            let suggested = openaps["suggested"] as? [String: Any]
            enacted = openaps["enacted"] as? [String: Any]
            let newest = suggested ?? enacted
            s.iob = (openaps["iob"] as? [String: Any])?["iob"] as? Double
            let reason = newest?["reason"] as? String
            s.cob = newest?["COB"] as? Double ?? number(after: "COB: ", in: reason)
            s.isf = newest?["ISF"] as? Double
            s.target = newest?["current_target"] as? Double
            s.carbRatio = number(after: "CR: ", in: reason)
            s.autosens = newest?["sensitivityRatio"] as? Double
            s.eventualBG = newest?["eventualBG"] as? Double
            s.tdd = newest?["TDD"] as? Double ?? number(after: "TDD: ", in: reason)
            if let predicted = newest?["predBGs"] as? [String: Any] {
                let all = ["ZT", "IOB", "COB", "UAM"].flatMap { predicted[$0] as? [Double] ?? [] }
                s.minPredBG = all.min()
                s.maxPredBG = all.max()
            }
            s.statusAt = [newest?["timestamp"], enacted?["timestamp"], suggested?["deliverAt"]].compactMap { date($0) }.max()
        } else {
            return nil
        }
        // A temp basal the loop set, while it still runs.
        var temp: Double?
        if let rate = enacted?["rate"] as? Double, let minutes = enacted?["duration"] as? Double, minutes > 0,
           let start = date(enacted?["timestamp"]) ?? date(enacted?["deliverAt"]),
           now < start.addingTimeInterval(minutes * 60)
        {
            temp = rate
        }
        s.basalText = basalText(scheduled: scheduledBasal, temp: temp)
        return s
    }

    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    /// The number that follows `label` in the loop's reason text.
    private static func number(after label: String, in text: String?) -> Double? {
        guard let text, let range = text.range(of: label) else { return nil }
        let digits = text[range.upperBound...].prefix { $0.isNumber || $0 == "." }
        return Double(digits)
    }
}
