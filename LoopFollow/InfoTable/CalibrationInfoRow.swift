// LoopFollow
// CalibrationInfoRow.swift

// Fork-only: the Calibration info row: whether now is a good time to calibrate the CGM, by the checks
// of the Calibration Opportunity alarm, and what is in the way when it is not; while the graph is
// scrubbed, the same at that time. InfoType.swift, RetroSnapshot.swift and the Nightscout downloads
// only call in here.

import Foundation
import HealthKit

extension CGMCalibrationOpportunity {
    /// How long glucose must have been steady: the alarm's Steady For, or its default without one.
    static func currentSteadyMinutes(_ alarms: [Alarm] = Storage.shared.alarms.value) -> Int {
        let own = alarms.filter { $0.type == .calibrationOpportunity }
        guard let alarm = own.first(where: { $0.isEnabled }) ?? own.first else { return defaultSteadyMinutes }
        return steadyMinutes(alarm)
    }

    /// The blockers the row names first, in this order: glucose out of range, then what makes glucose
    /// move, as "Carbs" says more than "Moving". The others follow in the check's own order.
    private static let namedFirst = [
        "CGM outside 70-250 mg/dL",
        "carbs eaten recently",
        "insulin acting strongly",
        "exercise",
        "override in its first 2 hours",
        "temp target in its first 2 hours",
        "Trio expects glucose to move",
    ]

    /// The row: "Good", or the one thing in the way that says most. The alarm's At Most Every holds
    /// back alerts, not good times, so it has no part in this.
    static func rowText(_ opportunity: CGMCalibrationCheck.Opportunity) -> String {
        guard !opportunity.isOpportunity else { return "Good" }
        let blockers = opportunity.blockers
        let named = namedFirst.first { blockers.contains($0) }
        guard let shown = named ?? blockers.first else { return "" }
        return shortReason(shown, glucose: opportunity.glucose)
    }

    /// Runs when the newest reading gets too old for the row, should no new one update it before.
    static var rowExpiry: DispatchWorkItem?

    /// A blocker of `CGMCalibrationCheck.opportunity` in a word: beside the row's long name, more than
    /// about 8 letters wraps the row to a second line on an iPhone.
    static func shortReason(_ blocker: String, glucose: Double? = nil) -> String {
        switch blocker {
        case "no recent CGM reading": return "No BG"
        case "readings missing": return "BG gap"
        case "CGM outside 70-250 mg/dL": return (glucose ?? 0) > Double(CGMCalibrationCheck.high) ? "BG high" : "BG low"
        case "glucose changing", "trend arrow not flat": return "Moving"
        case "readings unstable": return "Jumpy"
        case "no recent loop", "no insulin activity", "no forecast": return "No loop"
        case "insulin acting strongly": return "Insulin"
        case "Trio expects glucose to move": return "Forecast"
        case "carbs eaten recently": return "Carbs"
        case "exercise": return "Exercise"
        case "override in its first 2 hours": return "Override"
        case "temp target in its first 2 hours": return "Target"
        case "new sensor": return "Sensor"
        default: return blocker
        }
    }
}

extension CGMCalibrationInputs.Loop {
    /// A past loop from the devicestatus history, as `CGMCalibrationInputs.loop(from:date:)` reads the
    /// latest one: insulin activity back in U per minute, and the forecast Trio uses.
    init(_ sample: DeviceStatusHistorySample) {
        let curves = sample.forecast?.curves ?? [:]
        let name = ["UAM", "COB", "IOB"].first { curves[$0]?.isEmpty == false }
        let values: [Int] = name.flatMap { curves[$0] } ?? []
        self.init(
            at: Date(timeIntervalSince1970: sample.date), activity: sample.insulinActivity.map { $0 / 60 },
            isf: sample.isf, forecastName: name, forecast: values.map { Double($0) }
        )
    }
}

extension MainViewController {
    /// Fork: the Calibration row, from the readings, loop and treatments as they stand. Empty while
    /// treatments are not downloaded, since carbs and overrides are then unknown, and with Loop, which
    /// uploads nothing on insulin activity the checks can use. "Good" does not outlive its reading: the
    /// row is checked again once that is over 10 minutes old. Main thread.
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

    /// Fork: the Calibration row while the graph is scrubbed to `date`: the same checks, on what was
    /// known a minute after that reading. `sample` is the loop cycle the other rows show. Nil, shown
    /// as a dash, after the newest reading, and where the downloaded data does not go back far enough
    /// before `date` to tell. Main thread.
    func calibrationRowText(at date: Date, sample: DeviceStatusHistorySample?) -> String? {
        guard Storage.shared.downloadTreatments.value, Storage.shared.device.value != "Loop",
              let oldest = bgData.first?.date, let newest = bgData.last?.date
        else { return nil }
        let time = date.timeIntervalSince1970
        let steadyMinutes = CGMCalibrationOpportunity.currentSteadyMinutes()
        // Treatments go back as far as the download; an override from before it seems to start there.
        let downloadStart = dateTimeUtils.getTimeIntervalNHoursAgo(N: 24 * Storage.shared.downloadDays.value)
        let lookback = max(CGMCalibrationCheck.newPreset, TimeInterval(steadyMinutes + 30) * 60)
        guard time <= newest + 30, time - max(oldest, downloadStart) >= lookback else { return nil }

        // No loop on this reading: the last one before it, which the checks take for up to 15 minutes.
        let history = DeviceStatusHistory.shared.state
        if sample == nil, time < history.coverageStart ?? .infinity { return nil }
        let cycle = sample ?? history.samples.last { $0.date <= time }

        let at = date.addingTimeInterval(60)
        let atStamp = at.timeIntervalSince1970
        let span: ClosedRange<TimeInterval> = (time - lookback - 1800) ... (time + 30)
        let recent: [ShareGlucoseData] = bgData.filter { span.contains($0.date) }
        let readings: [CGMCalibrationCheck.Reading] = recent.map { reading in
            CGMCalibrationCheck.Reading(at: Date(timeIntervalSince1970: reading.date), mgdl: Double(reading.rawSgv ?? reading.sgv), direction: reading.direction)
        }
        var presets: [CGMCalibrationCheck.Preset] = []
        if let override = overrideGraphData.last(where: { $0.date <= atStamp && atStamp < $0.endDate }) {
            presets.append(.init(kind: "Override", name: override.reason, start: Date(timeIntervalSince1970: override.date)))
        }
        if let target = tempTargetGraphData.last(where: { $0.date <= atStamp && atStamp < $0.endDate }) {
            presets.append(.init(kind: "Temp target", name: target.reason, start: Date(timeIntervalSince1970: target.date)))
        }
        // The sensor worn then: the latest start before it.
        let sensorStarts: [TimeInterval] = sensorStartGraphData.map(\.date) + [Storage.shared.sageInsertTime.value]
        let sensorStart = sensorStarts.filter { $0 > 0 && $0 <= atStamp }.max()

        let check = CGMCalibrationCheck(
            readings: readings,
            loop: cycle.map { CGMCalibrationInputs.Loop($0) },
            carbs: CGMCalibrationInputs.shared.carbs,
            presets: presets,
            sensorStart: sensorStart.map { Date(timeIntervalSince1970: $0) },
            profileISF: profileManager.isf(at: date)?.doubleValue(for: .milligramsPerDeciliter),
            mmol: false,
            exerciseTreatment: CGMCalibrationInputs.shared.exerciseRunning(at: at)
        )
        return CGMCalibrationOpportunity.rowText(
            check.opportunity(now: at, steadyMinutes: steadyMinutes, quiet: 0, lastCalibration: nil)
        )
    }
}
