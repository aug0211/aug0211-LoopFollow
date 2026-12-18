// LoopFollow
// SmoothedBG.swift

// Fork-only: while the Trio device smooths its glucose, LoopFollow shows Trio's smoothed BG, the
// value Trio uploads with each loop, in place of the raw reading: the number, delta and arrow, the
// Live Activity, alarms, Speak BG and the watch. Show Smoothed BG goes on, and the info table's
// Smoothed BG row shows the raw reading as Raw BG. The chart's dots stay the raw readings. It
// follows Trio on and off by itself: while Trio smooths, the two values it uploads for a reading
// differ. LoopFollow smooths nothing itself (TrioSmoothing.swift).
// BGData, the chart, the info table and DeviceStatusOpenAPS only call in here, so upstream changes
// there merge cleanly.

import Foundation
import HealthKit

enum SmoothedBG {
    /// Whether the Trio device smooths, as its uploads last showed.
    static let active = StorageValue<Bool>(key: "trioSmoothingActive", defaultValue: false)
    /// Show Smoothed BG was off until LoopFollow turned it on for Trio's smoothing.
    private static let turnedOnShow = StorageValue<Bool>(key: "trioSmoothingTurnedOnShow", defaultValue: false)

    // MARK: - Readings

    /// The raw readings of the last BG update, newest first.
    private(set) static var raw: [ShareGlucoseData] = []
    /// The chart's readings as Nightscout has them, oldest first.
    private(set) static var chartRaw: [ShareGlucoseData] = []
    /// Each reading's value and arrow while Trio smooths, by date: nil for one left out.
    private static var shownByDate: [TimeInterval: (sgv: Int, direction: String?)?] = [:]

    /// Trio's loops in the device status history: when each ran and the BG it uploaded.
    private static var loops: [TrioSmoothing.Loop] {
        DeviceStatusHistory.shared.state.samples.compactMap { sample in
            sample.smoothedBG.map { TrioSmoothing.Loop(date: sample.date, bg: $0) }
        }
    }

    private static func readings(_ data: [ShareGlucoseData]) -> [TrioSmoothing.Reading] {
        data.map { TrioSmoothing.Reading(date: $0.date, sgv: $0.sgv, isManual: $0.isManual) }
    }

    /// BGData hands in each update's readings, newest first, before anything shows them.
    static func received(_ data: [ShareGlucoseData]) {
        raw = data
        evaluate()
        shownByDate = [:]
        guard active.value else { return }
        let input = readings(data)
        for (reading, value) in zip(input, TrioSmoothing.shown(readings: input, loops: loops)) {
            shownByDate[reading.date] = value
        }
        // The newest reading waits for Trio's loop: once the wait is over it shows raw.
        if let newest = input.filter({ !$0.isManual }).max(by: { $0.date < $1.date }),
           let entry = shownByDate[newest.date], entry == nil
        {
            let wait = newest.date + TrioSmoothing.loopWait + 1 - Date().timeIntervalSince1970
            DispatchQueue.main.asyncAfter(deadline: .now() + max(wait, 1)) {
                TaskScheduler.shared.rescheduleTask(id: .fetchBG, to: Date())
            }
        }
    }

    /// BGData's readings for the chart window, oldest first: Trio's values while it smooths. The
    /// raw readings stay for the chart's dots and the Raw BG row.
    static func shown(_ bgData: [ShareGlucoseData]) -> [ShareGlucoseData] {
        chartRaw = bgData
        guard active.value else { return bgData }
        if let latest = bgData.last {
            DispatchQueue.main.async { showRawRow(latest.sgv) }
        }
        return bgData.compactMap { reading -> ShareGlucoseData? in
            guard let entry = shownByDate[reading.date] else { return reading }
            guard let value = entry else { return nil }
            var updated = reading
            updated.sgv = value.sgv
            if !reading.isManual { updated.direction = value.direction }
            return updated
        }
    }

    /// A reading as Trio ran on it.
    static func smoothed(_ reading: ShareGlucoseData) -> ShareGlucoseData {
        guard let entry = shownByDate[reading.date], let value = entry else { return reading }
        var updated = reading
        updated.sgv = value.sgv
        return updated
    }

    /// The chart's dots: the raw readings.
    static func chartReadings(_ bgData: [ShareGlucoseData]) -> [ShareGlucoseData] {
        active.value ? chartRaw : bgData
    }

    /// The Raw BG row at a scrub position on the chart, while Trio smooths; nil otherwise.
    static func rawRow(at time: TimeInterval) -> String? {
        guard active.value, let reading = chartRaw.last(where: { abs($0.date - time) <= 30 }) else { return nil }
        return Localizer.formatQuantity(Double(reading.sgv))
    }

    // MARK: - Following Trio

    /// Trio's loops changed: a change of its smoothing, or Trio's value for the reading waiting
    /// on it, shows at once with a fresh BG update.
    static func loopsChanged() {
        let waiting = shownByDate.values.contains { $0 == nil }
        guard evaluate() || (active.value && waiting) else { return }
        TaskScheduler.shared.rescheduleTask(id: .fetchBG, to: Date().addingTimeInterval(1))
    }

    /// Whether Trio smooths, from the two values it uploads for each reading; returns whether that
    /// changed. Only a Trio device smooths this way.
    @discardableResult
    private static func evaluate() -> Bool {
        let device = Storage.shared.device.value
        guard !device.isEmpty else { return false }
        let smoothing = device == "Trio" ? TrioSmoothing.smoothing(loops: loops, readings: readings(raw)) : false
        guard let smoothing, smoothing != active.value else { return false }
        set(smoothing)
        return true
    }

    private static func set(_ on: Bool) {
        active.value = on
        let show = Storage.shared.showSmoothedBG
        if on {
            if !show.value {
                show.value = true
                turnedOnShow.value = true
            }
        } else {
            if turnedOnShow.value {
                show.value = false
            }
            turnedOnShow.value = false
            DispatchQueue.main.async { showLoopRow() }
        }
        LogManager.shared.log(category: .nightscout, message: "Trio smoothing \(on ? "on: showing Trio's smoothed BG" : "off: showing the raw BG")")
    }

    // MARK: - Info table

    private static func showRawRow(_ sgv: Int) {
        guard active.value else { return }
        MainViewController.shared?.infoManager?.updateInfoData(
            type: .smoothedBG, value: HKQuantity(unit: .milligramsPerDeciliter, doubleValue: Double(sgv))
        )
    }

    /// The row shows Trio's loop BG again.
    private static func showLoopRow() {
        guard let bg = DeviceStatusHistory.shared.state.samples.last?.smoothedBG else { return }
        MainViewController.shared?.infoManager?.updateInfoData(
            type: .smoothedBG, value: HKQuantity(unit: .milligramsPerDeciliter, doubleValue: bg)
        )
    }
}
