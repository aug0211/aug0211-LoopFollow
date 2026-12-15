// LoopFollow
// AnalyticsBasalCheckView.swift

import SwiftUI

/// The Analytics card: a strip across the day, then one line for each block of time.
struct AnalyticsBasalCheckCard: View {
    let report: AnalyticsReport

    private var blocks: [AnalyticsBasalCheck.Block] {
        AnalyticsBasalCheck.blocks(AnalyticsBasalCheck.hours(report.basalSamples, gap: AnalyticsBasalCheck.defaultGap, days: .all))
    }

    var body: some View {
        let blocks = blocks
        NavigationLink(destination: AnalyticsBasalCheckView(report: report)) {
            HStack(alignment: .center, spacing: 8) {
                AnalyticsBasalDay(blocks: blocks, gap: AnalyticsBasalCheck.defaultGap)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Basal check. " + blocks.map(AnalyticsBasalDay.spoken).joined(separator: ". "))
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

                card(title: "Through the day", subtitle: nil) {
                    AnalyticsBasalDay(blocks: AnalyticsBasalCheck.blocks(hours), gap: gap)
                }

                if !hours.isEmpty {
                    card(title: "By hour", subtitle: "Scheduled is the current profile; delivered is Trio's median, temp basal plus SMBs") {
                        table(hours)
                    }
                }

                card(title: "How to read this", subtitle: nil) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Only hours with no carbs, fat or protein, no manual bolus and no override count, starting the chosen time after the last food or bolus. Each counted hour is one day's sample.")
                        Text("Trio fills a basal gap with temp basals and SMBs, so a flat BG doesn't show whether basal is right on its own. When Trio has to deliver well over scheduled to hold BG, and BG still sits above target or creeps up, that points at basal for that time of day. When it keeps delivering under scheduled, the reverse.")
                        Text("More or less means at least \(Self.percentOff(AnalyticsBasalCheck.highRatio)) over or \(Self.percentOff(AnalyticsBasalCheck.lowRatio)) under scheduled, as the median of the days.")
                        Text("Basal follows the clock and food doesn't. If a block of hours stays the same at 5h after food, on weekends and weekdays, it's less likely to be the tail of a meal.")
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

    /// How far a ratio is from scheduled, as a percent: 1.25 and 0.75 both give "25%".
    static func percentOff(_ ratio: Double) -> String {
        "\(Int((abs(ratio - 1) * 100).rounded()))%"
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
            Text("Sched and Deliv are U/h. Drift is the median change in BG from the start of the hour to its end. Faded rows have under \(AnalyticsBasalCheck.minimumDays) days.")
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

/// The day as a strip of 24 hours, then one line for each block: its time, what Trio did and the BG.
/// The dot on each line matches its color in the strip, so the lines are the key.
private struct AnalyticsBasalDay: View {
    let blocks: [AnalyticsBasalCheck.Block]
    let gap: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                strip
                hourLabels
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                ForEach(blocks) { block in
                    GridRow {
                        Circle()
                            .fill(Self.color(block.verdict))
                            .frame(width: 8, height: 8)
                        Text(Self.range(block))
                            .monospacedDigit()
                        Text(Self.words(block.verdict, ratio: block.ratio))
                            .foregroundColor(block.verdict == .noData ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Self.bgText(block.medianBG))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                            .gridColumnAlignment(.trailing)
                    }
                }
            }
            .font(.footnote)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            if blocks.contains(where: { $0.verdict == .noData }) {
                Text("An hour counts on days it starts \(gap)h+ after food or a bolus, with no override. It needs \(AnalyticsBasalCheck.minimumDays) days.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var strip: some View {
        HStack(spacing: 1) {
            ForEach(0 ..< 24, id: \.self) { hour in
                Rectangle()
                    .fill(Self.color(verdict(at: hour)))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 18)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private func verdict(at hour: Int) -> AnalyticsBasalCheck.Verdict {
        blocks.first { $0.first <= hour && hour <= $0.last }?.verdict ?? .noData
    }

    /// 12 AM, 6 AM, 12 PM and 6 PM, each starting where its hour starts in the strip.
    private var hourLabels: some View {
        HStack(spacing: 0) {
            ForEach([0, 6, 12, 18], id: \.self) { hour in
                Text(AnalyticsEngine.hourText(hour))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.caption2)
        .foregroundColor(.secondary)
    }

    static func color(_ verdict: AnalyticsBasalCheck.Verdict) -> Color {
        switch verdict {
        case .more: return .indigo
        case .less: return .cyan
        case .aboutRight: return .green
        case .noData: return Color(.systemFill)
        }
    }

    static func words(_ verdict: AnalyticsBasalCheck.Verdict, ratio: Double?) -> String {
        let off = ratio.map { AnalyticsBasalCheckView.percentOff($0) + " " } ?? ""
        switch verdict {
        case .more: return "Trio gave \(off)more"
        case .less: return "Trio gave \(off)less"
        case .aboutRight: return "About as scheduled"
        case .noData: return "Not enough data"
        }
    }

    static func bgText(_ mgdl: Double?) -> String {
        guard let mgdl else { return "" }
        return "BG " + Localizer.toDisplayUnits(String(Int(mgdl.rounded())))
    }

    /// "12–6 AM", "7 AM–9 PM", or "All day".
    static func range(_ block: AnalyticsBasalCheck.Block) -> String {
        let end = block.last + 1
        if block.first == 0, end == 24 { return "All day" }
        let start = AnalyticsEngine.hourText(block.first)
        let finish = AnalyticsEngine.hourText(end)
        let startParts = start.split(separator: " ")
        let finishParts = finish.split(separator: " ")
        if startParts.count == 2, finishParts.count == 2, startParts[1] == finishParts[1] {
            return "\(startParts[0])–\(finish)"
        }
        return "\(start)–\(finish)"
    }

    static func spoken(_ block: AnalyticsBasalCheck.Block) -> String {
        range(block) + ", " + words(block.verdict, ratio: block.ratio)
    }
}
