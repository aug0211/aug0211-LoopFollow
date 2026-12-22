// LoopFollow
// CalibrationInfoRow.swift

// Fork-only: the Calibration info row: whether now is a good time to calibrate the CGM, by the checks
// of the Calibration Opportunity alarm, and what is in the way when it is not. InfoType.swift and the
// Nightscout downloads only call in here.

import Foundation

extension CGMCalibrationOpportunity {
    /// How long glucose must have been steady: the alarm's Steady For, or its default without one.
    static func currentSteadyMinutes(_ alarms: [Alarm] = Storage.shared.alarms.value) -> Int {
        let own = alarms.filter { $0.type == .calibrationOpportunity }
        guard let alarm = own.first(where: { $0.isEnabled }) ?? own.first else { return defaultSteadyMinutes }
        return steadyMinutes(alarm)
    }

    /// The row: "Good now", or what is in the way, the first with how many more: "Carbs +2". The
    /// alarm's At Most Every holds back alerts, not good times, so it has no part in this.
    static func rowText(_ opportunity: CGMCalibrationCheck.Opportunity) -> String {
        guard !opportunity.isOpportunity else { return "Good now" }
        var reasons: [String] = []
        for reason in opportunity.blockers.map(shortReason) where !reasons.contains(reason) {
            reasons.append(reason)
        }
        guard let first = reasons.first else { return "" }
        return reasons.count == 1 ? first : "\(first) +\(reasons.count - 1)"
    }

    /// Runs when the newest reading gets too old for the row, should no new one update it before.
    static var rowExpiry: DispatchWorkItem?

    /// A blocker of `CGMCalibrationCheck.opportunity` in a word or two, to fit the info table.
    static func shortReason(_ blocker: String) -> String {
        switch blocker {
        case "no recent CGM reading": return "No CGM"
        case "readings missing": return "CGM gap"
        case "CGM outside 70-250 mg/dL": return "Out of range"
        case "glucose changing", "trend arrow not flat": return "BG moving"
        case "readings unstable": return "BG jumpy"
        case "no recent loop", "no insulin activity", "no forecast": return "No loop"
        case "insulin acting strongly": return "Insulin"
        case "Trio expects glucose to move": return "Forecast"
        case "carbs eaten recently": return "Carbs"
        case "exercise": return "Exercise"
        case "override in its first 2 hours": return "Override"
        case "temp target in its first 2 hours": return "Temp target"
        case "new sensor": return "New sensor"
        default: return blocker
        }
    }
}

extension MainViewController {
    /// Fork: the Calibration row, from the readings, loop and treatments as they stand. Empty while
    /// treatments are not downloaded, since carbs and overrides are then unknown, and with Loop, which
    /// uploads nothing on insulin activity the checks can use. A "Good now" does not outlive its reading: the row is checked again once that is over 10 minutes old. Main thread.
    func updateCalibrationRow() {
        CGMCalibrationOpportunity.rowExpiry?.cancel()
        CGMCalibrationOpportunity.rowExpiry = nil
        guard Storage.shared.downloadTreatments.value, Storage.shared.device.value != "Loop", !bgData.isEmpty else {
            infoManager?.clearInfoData(type: .calibration)
            return
        }
        let opportunity = CGMCalibrationCheck.current().opportunity(
            steadyMinutes: CGMCalibrationOpportunity.currentSteadyMinutes(), quiet: 0, lastCalibration: nil
        )
        infoManager?.updateInfoData(type: .calibration, value: CGMCalibrationOpportunity.rowText(opportunity))

        guard opportunity.isOpportunity, let newest = bgData.last?.date else { return }
        let expiry = DispatchWorkItem { [weak self] in self?.updateCalibrationRow() }
        CGMCalibrationOpportunity.rowExpiry = expiry
        let wait = max(newest + 10 * 60 + 5 - Date().timeIntervalSince1970, 5)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: expiry)
    }
}
