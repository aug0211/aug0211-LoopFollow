// LoopFollow
// AnalyticsIdeasView.swift

import Charts
import SwiftUI

/// The button on the Analytics page that opens the ideas.
struct AnalyticsIdeasButton: View {
    let ideas: [AnalyticsIdea]
    let report: AnalyticsReport

    var body: some View {
        NavigationLink(destination: AnalyticsIdeasView(ideas: ideas, report: report)) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(Color.white.opacity(0.22))
                    Image(systemName: "lightbulb.max.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ideas.isEmpty ? "No ideas from this period" : "\(ideas.count) idea\(ideas.count == 1 ? "" : "s") to talk over")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text("Changes to consider with your care team, and why")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundColor(.white.opacity(0.8))
            }
            .padding(16)
            .background(
                LinearGradient(colors: [Color(red: 0.98, green: 0.62, blue: 0.20), Color(red: 0.93, green: 0.36, blue: 0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: Color.orange.opacity(0.3), radius: 10, y: 5)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }
}

/// Ideas drawn from the data, each with a picture of the evidence and how the idea came about.
struct AnalyticsIdeasView: View {
    let ideas: [AnalyticsIdea]
    let report: AnalyticsReport

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                notice
                if ideas.isEmpty {
                    empty
                } else {
                    ForEach(ideas) { idea in
                        AnalyticsIdeaCard(idea: idea, report: report)
                    }
                }
            }
            .padding()
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Ideas")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var notice: some View {
        Label {
            Text("These are ideas drawn from patterns in past data, not medical advice. Each one says what it's based on. Talk them over with your care team before changing anything.")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "stethoscope")
                .foregroundColor(.orange)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.orange.opacity(0.12)))
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nothing to suggest for this period")
                .font(.headline)
            Text("Ideas come from:")
                .font(.subheadline)
                .foregroundColor(.secondary)
            ForEach([
                "Trio adding or holding back insulin at the same overnight hours on most clean nights",
                "A setting that went better at an earlier value it held for 5+ days",
                "Patterns under \"Worth a look\"",
                "A setting that kept going back and forth",
                "Time in range slipping across the period",
            ], id: \.self) { text in
                Label(text, systemImage: "circle.fill")
                    .labelStyle(AnalyticsBulletLabelStyle(tint: .secondary))
                    .font(.subheadline)
            }
            Text("A longer period gives more to go on.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }
}

private extension AnalyticsIdea.Topic {
    var tint: Color {
        switch self {
        case .basal: return .indigo
        case .settings: return .green
        case .habits: return .purple
        case .pattern: return .orange
        case .trend: return .pink
        }
    }
}

private struct AnalyticsIdeaCard: View {
    let idea: AnalyticsIdea
    let report: AnalyticsReport

    private var tint: Color { idea.topic.tint }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().fill(tint.opacity(0.16))
                    Image(systemName: idea.symbol)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(tint)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(idea.topic.title.uppercased())
                        .font(.caption2.weight(.heavy))
                        .tracking(0.6)
                        .foregroundColor(tint)
                    Text(idea.title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(idea.summary)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            AnalyticsIdeaVisual(idea: idea, tint: tint, report: report)

            section("Why this idea", symbol: "magnifyingglass") {
                ForEach(idea.why, id: \.self) { text in
                    Label(text, systemImage: "circle.fill")
                        .labelStyle(AnalyticsBulletLabelStyle(tint: tint))
                        .font(.subheadline)
                }
            }

            section("To talk over", symbol: "bubble.left.and.bubble.right.fill") {
                ForEach(Array(idea.discuss.enumerated()), id: \.offset) { index, text in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(tint))
                        Text(text)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if let caveat = idea.caveat {
                Label {
                    Text(caveat)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(tint.opacity(0.25), lineWidth: 1))
    }

    private func section<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(tint)
            content()
        }
    }
}

struct AnalyticsBulletLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon
                .font(.system(size: 5))
                .foregroundColor(tint)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            configuration.title
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Visuals

private struct AnalyticsIdeaVisual: View {
    let idea: AnalyticsIdea
    let tint: Color
    let report: AnalyticsReport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch idea.visual {
            case let .overnight(hours, highlighted):
                OvernightIdeaChart(hours: hours, highlighted: highlighted, tint: tint)
                    .frame(height: 170)
                legend([(Color.secondary, "Scheduled now"), (tint, "Trio's typical delivery")])
            case let .stretches(stretches, recent, unit):
                StretchesIdeaChart(stretches: stretches, recent: recent, unit: unit)
            case let .steps(points, returns, unit):
                StepsIdeaChart(points: points, returns: returns, unit: unit, tint: tint)
                    .frame(height: 150)
                legend([(tint, "Value"), (Color.orange, "Back to an earlier value")])
            case let .trend(weeks, sittings):
                AnalyticsTrendChart(weeks: weeks, sittings: sittings)
                    .frame(height: 120)
                if !sittings.isEmpty { legend([(Color.green, "Time in range"), (Color.purple, "Settings edited")]) }
            case let .curves(finding):
                let flagged = finding.instances.filter(\.flagged).prefix(12).map(\.curve)
                if !flagged.isEmpty {
                    AnalyticsSparkline(curves: Array(flagged), emphasized: AnalyticsEngine.medianCurve(Array(flagged)), tint: tint,
                                       lowLine: report.lowLine, highLine: report.highLine)
                        .frame(height: 90)
                    Text("Each time it happened, lined up from 30 minutes before; the bold line is typical and the green band is the target range.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            case let .groups(groups, convert):
                AnalyticsGroupBars(groups: groups, tint: tint, convert: convert)
                    .frame(height: 130)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.opacity(0.06)))
    }

    private func legend(_ items: [(Color, String)]) -> some View {
        HStack(spacing: 14) {
            ForEach(items, id: \.1) { item in
                HStack(spacing: 5) {
                    Circle().fill(item.0).frame(width: 8, height: 8)
                    Text(item.1)
                }
            }
        }
        .font(.caption2)
        .foregroundColor(.secondary)
    }
}

/// Scheduled basal now (dashed steps) against Trio's typical delivery (bars), 12–7 AM.
private struct OvernightIdeaChart: View {
    let hours: [AnalyticsIdea.OvernightHour]
    let highlighted: ClosedRange<Int>
    let tint: Color

    var body: some View {
        Chart {
            ForEach(hours) { hour in
                BarMark(x: .value("Hour", Double(hour.hour)), y: .value("Delivered", hour.delivered), width: .fixed(24))
                    .foregroundStyle(highlighted.contains(hour.hour) ? tint.gradient : Color.secondary.opacity(0.3).gradient)
                    .cornerRadius(4)
                    .annotation(position: .top, spacing: 2) {
                        if highlighted.contains(hour.hour) {
                            Text(AnalyticsIdeas.rate(hour.delivered))
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(tint)
                        }
                    }
            }
            ForEach(hours) { hour in
                RuleMark(xStart: .value("From", Double(hour.hour) - 0.45), xEnd: .value("To", Double(hour.hour) + 0.45),
                         y: .value("Scheduled", hour.scheduled))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, dash: [4, 3]))
                    .foregroundStyle(Color.primary.opacity(0.7))
            }
        }
        .chartXScale(domain: -0.6 ... 6.6)
        .chartXAxis {
            AxisMarks(values: (0 ... 6).map(Double.init)) { value in
                AxisValueLabel {
                    if let hour = value.as(Double.self) { Text(AnalyticsEngine.hourText(Int(hour))) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let number = value.as(Double.self) { Text(AnalyticsIdeas.value(number)) }
                }
            }
        }
        .chartYAxisLabel("U/h")
    }
}

/// Each steady stretch as a time-in-range bar, best starred, most recent tagged.
private struct StretchesIdeaChart: View {
    let stretches: [AnalyticsSettingsHistory.Stretch]
    let recent: Date
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(stretches.sorted { $0.start < $1.start }) { stretch in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("\(AnalyticsIdeas.value(stretch.value)) \(unit)")
                            .font(.subheadline.weight(stretch.best ? .bold : .regular).monospacedDigit())
                        if stretch.best {
                            Image(systemName: "star.fill").font(.caption2).foregroundColor(.yellow)
                        }
                        if stretch.start == recent {
                            Text("MOST RECENT")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        }
                        Spacer()
                        Text("\(stretch.days) days from \(stretch.start.formatted(.dateTime.month(.abbreviated).day()))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    GeometryReader { geometry in
                        HStack(spacing: 0) {
                            Rectangle().fill(Color.red.opacity(0.8)).frame(width: geometry.size.width * stretch.low)
                            Rectangle().fill(Color.green.opacity(stretch.best ? 1 : 0.6)).frame(width: geometry.size.width * stretch.timeInRange)
                            Rectangle().fill(Color.orange.opacity(0.7))
                        }
                        .clipShape(Capsule())
                    }
                    .frame(height: 10)
                    HStack {
                        Text("\(String(format: "%.1f", stretch.low * 100))% low")
                            .foregroundColor(stretch.low >= 0.04 ? .red : .secondary)
                        Spacer()
                        Text("\(AnalyticsEngine.percent(stretch.timeInRange)) in range")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(AnalyticsEngine.percent(stretch.high)) high")
                            .foregroundColor(.secondary)
                    }
                    .font(.caption2.monospacedDigit())
                }
            }
        }
    }
}

/// One time of day's setting over the period, with returns to an earlier value circled.
private struct StepsIdeaChart: View {
    let points: [AnalyticsSettingsHistory.Point]
    let returns: [AnalyticsSettingsHistory.Point]
    let unit: String
    let tint: Color

    var body: some View {
        let line = points + (points.last.map { [AnalyticsSettingsHistory.Point(date: max(Date(), $0.date.addingTimeInterval(60)), value: $0.value)] } ?? [])
        Chart {
            ForEach(line) { point in
                LineMark(x: .value("Date", point.date), y: .value(unit, point.value))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 2.4))
            }
            ForEach(returns) { point in
                PointMark(x: .value("Date", point.date), y: .value(unit, point.value))
                    .symbol(.circle)
                    .symbolSize(90)
                    .foregroundStyle(Color.orange)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxisLabel(unit)
    }
}
