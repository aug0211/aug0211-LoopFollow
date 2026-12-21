// LoopFollow
// UrgentLowRule.swift

// Fork-only: the Urgent Low rule of a Low alarm with "Use Raw BG Too", as LF Hub checks it
// (Engine/Alarms/UrgentLow.Fork.cs). LowBGCondition.swift, Alarm.swift, HubClient.swift and
// AppDelegate.swift only call in here.

import Combine
import Foundation

/// With Trio smoothing glucose, smoothing lags a fast fall, so a Low alarm with "Use Raw BG Too"
/// fires when the smoothed value OR the raw CGM reading is at or below its limit. When smoothing is
/// on and the newest reading's raw value is unknown (it came from Dexcom Share, which carries only the
/// smoothed value), it checks the smoothed value against a limit raised by 10 mg/dL (0.6 mmol/L).
/// Every other setting of the alarm (persistence, forecast, rising) applies as it is. Without
/// smoothing the raw reading is the value, and the alarm works exactly as a plain Low alarm.
enum UrgentLowRule {
    static let raisedMgdl = 10.0
    static let raisedMmol = 0.6

    /// The LF Hub API version that applies the rule. An older hub checks such an alarm as a plain Low
    /// alarm, so this app checks it too.
    static let hubAPI = 3

    /// Smoothing is on, and the newest reading's raw value is unknown.
    static func rawUnavailable(_ data: AlarmData) -> Bool {
        data.smoothingOn == true && data.bgReadings.last.map { $0.rawSgv == nil } == true
    }

    /// The limit, in mg/dL, checked against the smoothed value while the raw reading is unavailable.
    static func raisedLimit(_ belowMgdl: Double, mmol: Bool) -> Double {
        belowMgdl + (mmol ? raisedMmol * GlucoseConversion.mmolToMgDl : raisedMgdl)
    }

    static func evaluate(alarm: Alarm, data: AlarmData) -> Bool {
        var plain = alarm
        plain.useRawBG = false
        let low = LowBGCondition()
        let fired: Bool
        if rawUnavailable(data) {
            if let below = plain.belowBG { plain.belowBG = raisedLimit(below, mmol: isMmol(data)) }
            fired = low.evaluate(alarm: plain, data: data, now: Date())
        } else {
            fired = low.evaluate(alarm: plain, data: data, now: Date())
                || low.evaluate(alarm: plain, data: onRaw(data), now: Date())
        }
        bodies[alarm.id] = fired ? body(alarm: alarm, data: data) : nil
        return fired
    }

    /// The readings with each raw value in place of the smoothed one, where it is known.
    static func onRaw(_ data: AlarmData) -> AlarmData {
        var raw = data
        raw.bgReadings = data.bgReadings.map { GlucoseValue(sgv: $0.rawSgv ?? $0.sgv, date: $0.date, rawSgv: $0.rawSgv) }
        return raw
    }

    /// The alert's text, saying why it fired: "Urgent low: raw 52, smoothed 61", or, while the raw
    /// reading is unavailable, "Urgent low: smoothed 63, raw BG unavailable, limit raised by 10 mg/dL".
    /// Nil without smoothing, where the raw reading is the value, so the alert reads as it always has.
    static func body(alarm: Alarm, data: AlarmData) -> String? {
        guard alarm.type == .low, alarm.useRawBG == true, let latest = data.bgReadings.last else { return nil }
        let trimmed = alarm.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Urgent Low" : trimmed
        let mmol = isMmol(data)
        if rawUnavailable(data) {
            let raised = mmol ? String(format: "%.1f mmol/L", raisedMmol) : String(format: "%.0f mg/dL", raisedMgdl)
            return "\(name): smoothed \(units(latest.sgv, mmol)), raw BG unavailable, limit raised by \(raised)"
        }
        guard let raw = latest.rawSgv, raw != latest.sgv else { return nil }
        return "\(name): raw \(units(raw, mmol)), smoothed \(units(latest.sgv, mmol))"
    }

    /// Each Urgent Low alarm's text from its last firing, by id, for its notification. Main thread.
    static var bodies: [UUID: String] = [:]

    /// While LF Hub drives the alarms, an alarm with the rule is checked here too when the hub is too
    /// old to apply it: it would otherwise only fire on the smoothed value.
    static func checkedHere(_ alarm: Alarm, hubAPI: Int?) -> Bool {
        alarm.type == .low && alarm.useRawBG == true && (hubAPI ?? 0) < Self.hubAPI
    }

    private static func isMmol(_ data: AlarmData) -> Bool {
        data.mmol ?? (UnitSettingsStore.shared.glucoseUnit == .mmolL)
    }

    private static func units(_ mgdl: Int, _ mmol: Bool) -> String {
        mmol ? String(format: "%.1f", GlucoseConversion.toMmol(Double(mgdl))) : String(mgdl)
    }

    // MARK: Defaults

    /// "Use Raw BG Too" starts on for the Low alarm with the lowest limit (the lowest one switched on,
    /// when any is) and off for the others, while no Low alarm has it set. Nil when there is nothing to assign.
    static func withDefaults(_ alarms: [Alarm]) -> [Alarm]? {
        let lows = alarms.indices.filter { alarms[$0].type == .low }
        guard !lows.isEmpty, lows.allSatisfy({ alarms[$0].useRawBG == nil }) else { return nil }
        let enabled = lows.filter { alarms[$0].isEnabled }
        guard let lowest = (enabled.isEmpty ? lows : enabled)
            .min(by: { (alarms[$0].belowBG ?? .infinity) < (alarms[$1].belowBG ?? .infinity) })
        else { return nil }
        var result = alarms
        for index in lows {
            result[index].useRawBG = index == lowest
        }
        return result
    }

    private static var subscription: AnyCancellable?

    /// Assigns the defaults now and whenever the alarms change, as when onboarding adds its alarms.
    static func observeDefaults() {
        guard subscription == nil else { return }
        subscription = Storage.shared.alarms.$value
            .receive(on: DispatchQueue.main)
            .sink { alarms in
                guard let assigned = UrgentLowRule.withDefaults(alarms) else { return }
                if let urgent = assigned.first(where: { $0.useRawBG == true }) {
                    LogManager.shared.log(category: .alarm, message: "Use Raw BG Too on for \(urgent.name), the lowest Low alarm")
                }
                Storage.shared.alarms.value = assigned
            }
    }
}
