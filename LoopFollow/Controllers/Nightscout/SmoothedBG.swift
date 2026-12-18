// LoopFollow
// SmoothedBG.swift

// Fork-only: while the Trio device smooths its glucose, LoopFollow shows what Trio's algorithm
// sees. The number, delta and arrow, the Live Activity, the watch, alarms and statistics use the
// smoothed BG, Show Smoothed BG goes on, and the info table's Smoothed BG row shows the sensor's
// raw reading as Raw BG. The chart's dots stay the sensor's readings. It follows Trio on and off
// by itself, without a word: Trio's loops in Nightscout tell which BG it ran on.
// BGData, the chart, the info table, Stats and DeviceStatusOpenAPS only call in here, so upstream
// changes there merge cleanly.

import Foundation
import HealthKit

enum SmoothedBG {
    /// Whether the Trio device smooths, as its loops last showed.
    static let active = StorageValue<Bool>(key: "trioSmoothingActive", defaultValue: false)
    /// When LoopFollow last saw Trio's smoothing go on.
    private static let activeSince = StorageValue<Date>(key: "trioSmoothingActiveSince", defaultValue: .distantPast)
    /// Show Smoothed BG was off until LoopFollow turned it on for Trio's smoothing.
    private static let turnedOnShow = StorageValue<Bool>(key: "trioSmoothingTurnedOnShow", defaultValue: false)

    /// Trio smooths the day before its smoothing went on, and every reading after; older ones
    /// it ran on raw.
    static var smoothedFrom: TimeInterval? {
        active.value ? activeSince.value.timeIntervalSince1970 - 24 * 3600 : nil
    }

    // MARK: - Readings

    /// The sensor's readings of the last BG update, newest first.
    private(set) static var raw: [ShareGlucoseData] = []
    /// The chart's readings as the sensor gave them, oldest first.
    private(set) static var chartRaw: [ShareGlucoseData] = []
    /// Each sensor reading's smoothed value and arrow, by its date.
    private static var smoothedByDate: [TimeInterval: (sgv: Int, direction: String?)] = [:]

    /// BGData hands in each update's readings, newest first, before anything shows them.
    static func received(_ data: [ShareGlucoseData]) {
        raw = data
        evaluate()
        smoothedByDate = active.value ? smoothedValues(data, from: smoothedFrom ?? 0) : [:]
    }

    /// BGData's readings for the chart window, oldest first: smoothed while Trio smooths. The
    /// sensor's stay for the chart's dots and the Raw BG row.
    static func shown(_ bgData: [ShareGlucoseData]) -> [ShareGlucoseData] {
        chartRaw = bgData
        guard active.value else { return bgData }
        if let latest = bgData.last {
            DispatchQueue.main.async { showRawRow(latest.sgv) }
        }
        return bgData.map(smoothed)
    }

    /// A reading as Trio's algorithm saw it.
    static func smoothed(_ reading: ShareGlucoseData) -> ShareGlucoseData {
        guard let value = smoothedByDate[reading.date] else { return reading }
        var updated = reading
        updated.sgv = value.sgv
        updated.direction = value.direction
        return updated
    }

    /// The chart's dots: the sensor's readings.
    static func chartReadings(_ bgData: [ShareGlucoseData]) -> [ShareGlucoseData] {
        active.value && chartRaw.count == bgData.count ? chartRaw : bgData
    }

    /// The Raw BG row at a scrub position on the chart, while Trio smooths; nil otherwise.
    static func rawRow(at time: TimeInterval) -> String? {
        guard active.value, let reading = chartRaw.last(where: { abs($0.date - time) <= 30 }) else { return nil }
        return Localizer.formatQuantity(Double(reading.sgv))
    }

    /// Readings for Statistics, oldest first, smoothed as Trio saw them.
    static func forStats(_ readings: [ShareGlucoseData]) -> [ShareGlucoseData] {
        guard let from = smoothedFrom, !readings.isEmpty else { return readings }
        let key = StatsKey(count: readings.count, first: readings.first?.date ?? 0, last: readings.last?.date ?? 0, from: from)
        if key != statsKey {
            let values = smoothedValues(readings, from: from)
            statsCache = readings.map { reading in
                guard let value = values[reading.date] else { return reading }
                var updated = reading
                updated.sgv = value.sgv
                updated.direction = value.direction
                return updated
            }
            statsKey = key
        }
        return statsCache
    }

    private struct StatsKey: Equatable {
        var count: Int
        var first: TimeInterval
        var last: TimeInterval
        var from: TimeInterval
    }

    private static var statsKey: StatsKey?
    private static var statsCache: [ShareGlucoseData] = []

    /// Analytics' readings, smoothed as Trio saw them; `from` is `smoothedFrom` read beforehand.
    static func forAnalytics(_ readings: [AnalyticsReading], from: TimeInterval?) -> [AnalyticsReading] {
        guard let from, !readings.isEmpty else { return readings }
        let values = TrioSmoothing.smoothed(readings.map { TrioSmoothing.Reading(date: $0.date.timeIntervalSince1970, sgv: $0.sgv) })
        return zip(readings, values).map { reading, value in
            reading.date.timeIntervalSince1970 >= from ? AnalyticsReading(date: reading.date, sgv: value) : reading
        }
    }

    /// Each sensor reading's smoothed value and arrow, by date; readings before `from` keep theirs.
    private static func smoothedValues(_ data: [ShareGlucoseData], from: TimeInterval) -> [TimeInterval: (sgv: Int, direction: String?)] {
        let readings = data.map { TrioSmoothing.Reading(date: $0.date, sgv: $0.sgv, isManual: $0.isManual) }
        var result: [TimeInterval: (sgv: Int, direction: String?)] = [:]
        for (reading, value) in zip(readings, TrioSmoothing.smoothedWithArrows(readings))
            where !reading.isManual && reading.date >= from
        {
            result[reading.date] = value
        }
        return result
    }

    // MARK: - Following Trio

    /// Trio's loops changed: a change of its smoothing shows at once, with a fresh BG update.
    static func loopsChanged() {
        guard evaluate() else { return }
        TaskScheduler.shared.rescheduleTask(id: .fetchBG, to: Date().addingTimeInterval(1))
    }

    /// Whether Trio's smoothing is on, from its loops in the device status history and the
    /// last readings; returns whether that changed. Only a Trio device smooths this way.
    @discardableResult
    private static func evaluate() -> Bool {
        let device = Storage.shared.device.value
        guard !device.isEmpty else { return false }
        let smoothing: Bool?
        if device == "Trio" {
            let loops = DeviceStatusHistory.shared.state.samples.compactMap { sample in
                sample.smoothedBG.map { TrioSmoothing.Loop(date: sample.date, bg: $0) }
            }
            smoothing = TrioSmoothing.smoothing(
                loops: loops,
                readings: raw.map { TrioSmoothing.Reading(date: $0.date, sgv: $0.sgv, isManual: $0.isManual) }
            )
        } else {
            smoothing = false
        }
        guard let smoothing, smoothing != active.value else { return false }
        set(smoothing)
        return true
    }

    private static func set(_ on: Bool) {
        active.value = on
        let show = Storage.shared.showSmoothedBG
        if on {
            activeSince.value = Date()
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
        statsKey = nil
        LogManager.shared.log(category: .nightscout, message: "Trio smoothing \(on ? "on: showing smoothed BG" : "off: showing the sensor's BG")")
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
