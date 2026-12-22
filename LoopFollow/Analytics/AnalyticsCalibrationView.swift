// LoopFollow
// AnalyticsCalibrationView.swift

import Charts
import SwiftUI

/// Good times to calibrate over the period: how often and how long, at what hours, and what was in
/// the way the rest of the time.
struct AnalyticsCalibrationCard: View {
    let calibration: AnalyticsStore.Calibration
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch calibration {
            case .idle:
                EmptyView()
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading Trio's records…")
                        .font(.subheadline.weight(.medium))
                }
            case .failed:
                message("Couldn't read Trio's records from Nightscout.")
                Button("Try again", action: retry)
                    .font(.subheadline.weight(.semibold))
            case let .ready(report):
                if report.checks == 0 {
                    message("No readings in this period.")
                } else if !report.hasLoops {
                    message("Nightscout has none of Trio's records for this period, so the checks can't tell what insulin and the forecast were doing.")
                } else {
                    content(report)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func content(_ report: AnalyticsCalibrationReport) -> some View {
        HStack(alignment: .top, spacing: 8) {
            stat(Self.perDayText(report), "a day")
            stat(Self.typicalText(report), "typical length")
            stat(Self.bestHoursText(report), "best hours")
        }

        if !report.windows.isEmpty {
            section("Good minutes a day, by hour") {
                AnalyticsCalibrationHours(minutes: report.minutesByHour)
                    .frame(height: 140)
            }
        }

        if !report.blockers.isEmpty {
            section("What was in the way") {
                VStack(spacing: 10) {
                    ForEach(report.blockers.prefix(8)) { blocker in
                        AnalyticsCalibrationBlockerRow(name: Self.title(blocker.name), share: blocker.share, longest: report.blockers[0].share)
                    }
                }
                Text("Share of all readings. Several can be in the way at once.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }

        if !report.windows.isEmpty {
            section("Most recent") {
                VStack(spacing: 8) {
                    ForEach(report.windows.suffix(5).reversed()) { window in
                        HStack(alignment: .firstTextBaseline) {
                            Text(Self.timeText(window, report.timeZone))
                                .font(.subheadline)
                            Spacer(minLength: 8)
                            Text(Self.lengthText(window))
                                .font(.subheadline.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }

        if report.calibrations > 0 {
            Label {
                Text(Self.calibrationsText(report))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "drop.fill").foregroundColor(.red)
            }
        }

        Text(Self.footnote(report))
            .font(.caption2)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold))
            content()
        }
    }

    private static func perDayText(_ report: AnalyticsCalibrationReport) -> String {
        let perDay = report.windowsPerDay
        return String(format: perDay < 10 ? "%.1f" : "%.0f", perDay)
    }

    private static func typicalText(_ report: AnalyticsCalibrationReport) -> String {
        guard let minutes = report.typicalMinutes else { return "None" }
        return "\(Int(minutes.rounded())) min"
    }

    private static func bestHoursText(_ report: AnalyticsCalibrationReport) -> String {
        guard let first = report.bestHours() else { return "None" }
        return AnalyticsCalibrationReport.hoursText(from: first)
    }

    /// "35 min at 112".
    private static func lengthText(_ window: AnalyticsCalibrationReport.Window) -> String {
        let minutes = Int(window.minutes.rounded())
        let glucose = Localizer.toDisplayUnits(String(window.glucose))
        return "\(minutes) min at \(glucose)"
    }

    private static func calibrationsText(_ report: AnalyticsCalibrationReport) -> String {
        let plural = report.calibrations == 1 ? "" : "s"
        return "\(report.calibrations) calibration\(plural) sent from this phone, \(report.calibrationsAtGoodTimes) at a good time"
    }

    /// The checks' own words, with a capital, and the range in the units shown.
    static func title(_ blocker: String) -> String {
        if blocker == "CGM outside 70-250 mg/dL" {
            let low = Localizer.toDisplayUnits("70")
            let high = Localizer.toDisplayUnits("250")
            return "CGM below \(low) or above \(high)"
        }
        return blocker.prefix(1).uppercased() + String(blocker.dropFirst())
    }

    /// "Tue, Dec 22, 1:05 AM".
    private static func timeText(_ window: AnalyticsCalibrationReport.Window, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMdjmm")
        return formatter.string(from: window.start)
    }

    static func footnote(_ report: AnalyticsCalibrationReport) -> String {
        let days = Int(report.days.rounded())
        let period = days == 1 ? "The last day" : "The last \(days) days"
        return "\(period) of the period, with glucose steady for \(report.steadyMinutes) minutes as in your Calibration Opportunity alarm. At Most Every, snoozes and the alarm's day and night settings are left out: this is when it was a good time, not when you were alerted."
    }
}

private struct AnalyticsCalibrationHours: View {
    /// 24 values, from midnight.
    let minutes: [Double]

    /// "2 min", "0.5 min".
    private static func minutesText(_ value: Double) -> String {
        String(format: value == value.rounded() ? "%.0f min" : "%.1f min", value)
    }

    var body: some View {
        Chart(Array(minutes.enumerated()), id: \.offset) { hour, value in
            BarMark(
                x: .value("Hour", Double(hour) + 0.5),
                y: .value("Minutes", value),
                width: .fixed(8)
            )
            .foregroundStyle(Color.blue)
            .cornerRadius(3)
            .accessibilityLabel(AnalyticsEngine.hourText(hour))
            .accessibilityValue("\(Int(value.rounded())) minutes a day")
        }
        .chartXScale(domain: 0.0 ... 24.0)
        .chartXAxis {
            AxisMarks(values: [0.0, 6.0, 12.0, 18.0]) { mark in
                AxisTick()
                AxisValueLabel(anchor: .topLeading) {
                    if let hour = mark.as(Double.self) { Text(AnalyticsEngine.hourText(Int(hour))) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine()
                AxisValueLabel {
                    if let value = mark.as(Double.self) { Text(Self.minutesText(value)) }
                }
            }
        }
    }
}

private struct AnalyticsCalibrationBlockerRow: View {
    let name: String
    let share: Double
    /// The most common one's share, which fills the row.
    let longest: Double

    private var filled: CGFloat { CGFloat(share / max(longest, 0.01)) }

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(name)
                    .font(.subheadline)
                Spacer(minLength: 8)
                Text(AnalyticsEngine.percent(share))
                    .font(.subheadline.monospacedDigit())
                    .foregroundColor(.secondary)
            }
            GeometryReader { geometry in
                Capsule()
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: max(geometry.size.width * filled, 4))
            }
            .frame(height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}
