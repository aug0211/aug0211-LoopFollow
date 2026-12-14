// LoopFollow
// AnalyticsBasalCheckView.swift

import Charts
import SwiftUI

/// The Analytics card: what Trio delivered against scheduled basal, hour by hour, away from food.
struct AnalyticsBasalCheckCard: View {
    let report: AnalyticsReport

    private var hours: [AnalyticsBasalHour] {
        AnalyticsBasalCheck.hours(report.basalSamples, gap: AnalyticsBasalCheck.defaultGap, days: .all)
    }

    var body: some View {
        NavigationLink(destination: AnalyticsBasalCheckView(report: report)) {
            VStack(alignment: .leading, spacing: 10) {
                AnalyticsBasalChart(hours: hours, compact: true)
                    .frame(height: 110)
                HStack {
                    Text(AnalyticsBasalCheckView.headline(AnalyticsBasalCheck.runs(hours)))
                        .font(.footnote)
                        .foregroundColor(.primary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.secondary)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Basal check. \(AnalyticsBasalCheckView.headline(AnalyticsBasalCheck.runs(hours)))")
    }
}

struct AnalyticsBasalCheckView: View {
    let report: AnalyticsReport
    @State private var gap = AnalyticsBasalCheck.defaultGap
    @State private var days: AnalyticsBasalCheck.DayFilter = .all

    private var hours: [AnalyticsBasalHour] {
        AnalyticsBasalCheck.hours(report.basalSamples, gap: gap, days: days)
    }

    var body: some View {
        let hours = hours
        let runs = AnalyticsBasalCheck.runs(hours)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Hours after food", selection: $gap) {
                        ForEach(AnalyticsBasalCheck.gapChoices, id: \.self) { Text("\($0)h after food").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Days", selection: $days) {
                        ForEach(AnalyticsBasalCheck.DayFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                card(title: "Delivered vs scheduled", subtitle: Self.headline(runs)) {
                    AnalyticsBasalChart(hours: hours, compact: false)
                        .frame(height: 190)
                    HStack(spacing: 14) {
                        legend(.indigo, "More than scheduled")
                        legend(.cyan, "Less than scheduled")
                        legend(.secondary.opacity(0.35), "Under \(AnalyticsBasalCheck.minimumDays) days")
                    }
                    .font(.caption2)
                    .foregroundColor(.secondary)
                }

                if !hours.isEmpty {
                    card(title: "BG in those hours", subtitle: "Median BG, and how much it moved within the hour") {
                        AnalyticsBasalBGChart(hours: hours)
                            .frame(height: 150)
                    }
                    card(title: "By hour", subtitle: "Scheduled is the current profile; delivered is Trio's median, temp basal plus SMBs") {
                        table(hours)
                    }
                }

                card(title: "How to read this", subtitle: nil) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Only hours with no carbs, fat or protein, no manual bolus and no override count, starting the chosen time after the last food or bolus. Each counted hour is one day's sample.")
                        Text("Trio fills a basal gap with temp basals and SMBs, so a flat BG doesn't show whether basal is right on its own. When Trio has to deliver well over scheduled to hold BG, and BG still sits above target or creeps up, that points at basal for that time of day. When it keeps delivering under scheduled, the reverse.")
                        Text("Basal follows the clock and food doesn't. If a run of hours stays the same at 5h after food, on weekends and weekdays, it's less likely to be the tail of a meal.")
                        Text("These are observations to take to your care team, not recommendations.")
                            .foregroundColor(.secondary)
                    }
                    .font(.footnote)
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Basal check")
        .navigationBarTitleDisplayMode(.inline)
    }

    static func headline(_ runs: [AnalyticsBasalCheck.Run]) -> String {
        guard !runs.isEmpty else {
            return "No run of hours where Trio clearly delivered more or less than scheduled on \(AnalyticsBasalCheck.calloutDays)+ days."
        }
        return runs.map { run in
            "\(run.added ? "More" : "Less") than scheduled \(AnalyticsEngine.hourText(run.first))–\(AnalyticsEngine.hourText(run.last + 1)) (median \(AnalyticsEngine.percent(run.ratio)))"
        }.joined(separator: ". ") + "."
    }

    private func table(_ hours: [AnalyticsBasalHour]) -> some View {
        VStack(spacing: 6) {
            row(["Hour", "Sched", "Deliv", "BG", "Drift", "Days"], header: true)
            Divider()
            ForEach(hours) { hour in
                row([
                    AnalyticsEngine.hourText(hour.hour),
                    scheduled(at: hour.hour).map { String(format: "%.2f", $0) } ?? "–",
                    String(format: "%.2f", hour.medianDelivered),
                    Localizer.toDisplayUnits(String(Int(hour.medianBG.rounded()))),
                    signed(hour.medianDrift),
                    "\(hour.days)",
                ], header: false)
                .opacity(hour.isThin ? 0.45 : 1)
            }
            Text("Sched and Deliv are U/h. Drift is the median change in BG from the start of the hour to its end.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        }
    }

    private func row(_ cells: [String], header: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, text in
                Text(text)
                    .frame(maxWidth: .infinity, alignment: index == 0 ? .leading : .trailing)
            }
        }
        .font(header ? .caption.weight(.semibold) : .caption.monospacedDigit())
        .foregroundColor(header ? .secondary : .primary)
    }

    private func scheduled(at hour: Int) -> Double? {
        guard let profile = report.latestProfile, !profile.basal.entries.isEmpty else { return nil }
        return profile.basal.value(atSecondsFromMidnight: hour * 3600 + 1800)
    }

    private func signed(_ mgdl: Double) -> String {
        let value = Int(mgdl.rounded())
        guard value != 0 else { return "0" }
        return (value > 0 ? "+" : "−") + Localizer.toDisplayUnits(String(abs(value)))
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text)
        }
    }

    private func card<Content: View>(title: String, subtitle: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            if let subtitle {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }
}

/// The 24 clock hours on a number axis, labeled every 6 hours. Labeling
/// each hour by name crowded all 24 names under the bars.
private enum AnalyticsHourAxis {
    static let domain = -0.5 ... 23.5
    static let labeledHours: [Double] = [0, 6, 12, 18]
    /// Half of a bar's width, in hours.
    static let barHalfWidth = 0.35

    /// A grid line and the hour's name at 12 AM, 6 AM, 12 PM and 6 PM.
    static func marks() -> some AxisContent {
        AxisMarks(values: labeledHours) { value in
            AxisGridLine()
            AxisValueLabel {
                if let hour = value.as(Double.self) { Text(AnalyticsEngine.hourText(Int(hour))) }
            }
        }
    }
}

/// Delivered ÷ scheduled for each clock hour, with all 24 hours on the axis.
private struct AnalyticsBasalChart: View {
    let hours: [AnalyticsBasalHour]
    let compact: Bool

    private var top: Double {
        max(200, (hours.map(\.ratio).max() ?? 0) * 100 * 1.15)
    }

    var body: some View {
        Chart {
            ForEach(hours) { hour in
                BarMark(
                    xStart: .value("Hour", Double(hour.hour) - AnalyticsHourAxis.barHalfWidth),
                    xEnd: .value("Hour", Double(hour.hour) + AnalyticsHourAxis.barHalfWidth),
                    // Both ends of the bar: with a single y, a bar on a number axis is
                    // drawn as a short block at that value.
                    yStart: .value("Base", 0.0),
                    yEnd: .value("Delivered", hour.ratio * 100)
                )
                .foregroundStyle(hour.ratio >= 1 ? Color.indigo.gradient : Color.cyan.gradient)
                .opacity(hour.isThin ? 0.35 : 1)
                .cornerRadius(3)
            }
            RuleMark(y: .value("Scheduled", 100))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(Color.secondary)
        }
        .chartXScale(domain: AnalyticsHourAxis.domain)
        .chartYScale(domain: 0 ... top)
        .chartPlotStyle { $0.clipped() }
        .chartXAxis { AnalyticsHourAxis.marks() }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let number = value.as(Double.self) { Text("\(Int(number))%") }
                }
            }
        }
        .chartYAxis(compact ? .hidden : .automatic)
        .overlay {
            if hours.isEmpty {
                Text("No hours clear of food yet")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
    }
}

/// Median BG per clock hour, with the hour's drift as a short tick.
private struct AnalyticsBasalBGChart: View {
    let hours: [AnalyticsBasalHour]

    var body: some View {
        let isMmol = UnitSettingsStore.shared.glucoseUnit != .mgdL
        let scale = isMmol ? 1 / 18.0182 : 1
        let values = hours.flatMap { [$0.medianBG, $0.medianBG + $0.medianDrift] }
        let low = ((values.min() ?? 80) - 15) * scale
        let high = ((values.max() ?? 180) + 15) * scale
        Chart {
            ForEach(hours) { hour in
                RuleMark(
                    x: .value("Hour", Double(hour.hour)),
                    yStart: .value("Start", hour.medianBG * scale),
                    yEnd: .value("End", (hour.medianBG + hour.medianDrift) * scale)
                )
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                .foregroundStyle(hour.medianDrift > 0 ? Color.orange : Color.teal)
                .opacity(hour.isThin ? 0.35 : 1)
                PointMark(
                    x: .value("Hour", Double(hour.hour)),
                    y: .value("BG", hour.medianBG * scale)
                )
                .symbolSize(30)
                .foregroundStyle(Color.green)
                .opacity(hour.isThin ? 0.35 : 1)
            }
        }
        .chartXScale(domain: AnalyticsHourAxis.domain)
        .chartYScale(domain: low ... max(high, low + 1))
        .chartPlotStyle { $0.clipped() }
        .chartXAxis { AnalyticsHourAxis.marks() }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4))
        }
    }
}
