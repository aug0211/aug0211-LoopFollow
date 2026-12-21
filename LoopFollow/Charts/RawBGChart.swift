// LoopFollow
// RawBGChart.swift

// Fork-only: Trio's raw reading on the main graph while Trio smooths (SmoothedGlucose): a faint grey
// line behind the readings, a line in a reading's pill, and the graph setting. BGChartView.swift,
// BGChartModel.swift and GraphSettingsView.swift only call in here.

import Charts
import SwiftUI

enum RawBGChart {
    /// The faint raw line, one series per run of smoothed readings.
    @ChartContentBuilder
    static func marks(_ points: [SmoothedGlucose.RawPoint]) -> some ChartContent {
        ForEach(points) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("bg", pt.value),
                series: .value("series", "raw-\(pt.segment)")
            )
            .foregroundStyle(Color(.systemGray).opacity(0.45))
            .lineStyle(StrokeStyle(lineWidth: 1.2))
            .interpolationMethod(.linear)
        }
    }

    /// "\nRaw 52" for a tapped reading's pill, under its value, when the reading is smoothed and its
    /// raw value differs; empty otherwise.
    static func pillLine(at date: Date) -> String {
        guard let raw = SmoothedGlucose.shownRaw(at: date.timeIntervalSince1970, in: MainViewController.shared?.bgData ?? [])
        else { return "" }
        return "\nRaw \(Localizer.toDisplayUnits(String(raw)))"
    }

    /// The loop's smoothed BG, where the readings are not already the smoothed values.
    static func loopSmoothedBG(_ sample: DeviceStatusHistorySample, readings: [ShareGlucoseData]) -> Double? {
        SmoothedGlucose.isSmoothed(at: sample.date, in: readings) ? nil : sample.smoothedBG
    }
}

/// Fork: Graph Settings' switch for the raw line.
struct ShowRawBGToggle: View {
    @ObservedObject private var showRawBG = Storage.shared.showRawBG

    var body: some View {
        Toggle("Show Raw BG", isOn: $showRawBG.value)
            .onChange(of: showRawBG.value) { _ in Observable.shared.chartSettingsChanged.value = true }
    }
}
