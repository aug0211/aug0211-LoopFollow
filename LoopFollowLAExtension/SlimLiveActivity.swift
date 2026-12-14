// LoopFollow
// SlimLiveActivity.swift

// Fork-only Slim Live Activity (Sweet Dreams layout) and the lock screen card
// color. Kept out of LoopFollowLiveActivity.swift, which only routes here, so
// upstream changes there merge cleanly.

import ActivityKit
import Charts
import SwiftUI
import WidgetKit

// MARK: - Slim Dynamic Island

func makeSlimDynamicIsland(context: ActivityViewContext<GlucoseLiveActivityAttributes>) -> DynamicIsland {
    let snapshot = context.state.snapshot
    let tap = URL(string: "\(AppGroupID.urlScheme)://la-tap")!

    return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
            Link(destination: tap) {
                SlimExpandedLeadingView(snapshot: snapshot)
                    .overlay(SlimRenewalOverlay(show: snapshot.showRenewalOverlay))
            }
            .id(context.state.seq)
        }
        DynamicIslandExpandedRegion(.trailing) {
            Link(destination: tap) {
                SlimExpandedTrailingView(snapshot: snapshot)
                    .overlay(SlimRenewalOverlay(show: snapshot.showRenewalOverlay))
            }
            .id(context.state.seq)
        }
        DynamicIslandExpandedRegion(.bottom) {
            Link(destination: tap) {
                SlimExpandedBottomView(snapshot: snapshot)
                    .overlay(SlimRenewalOverlay(show: snapshot.showRenewalOverlay, showText: true))
            }
            .id(context.state.seq)
        }
    } compactLeading: {
        SlimCompactLeadingView(snapshot: snapshot)
            .id(context.state.seq)
    } compactTrailing: {
        SlimCompactTrailingView(snapshot: snapshot)
            .id(context.state.seq)
    } minimal: {
        SlimMinimalView(snapshot: snapshot)
            .id(context.state.seq)
    }
    // The system's neutral keyline, as Sweet Dreams has.
    .keylineTint(nil)
    // Own side margins so the measured Sweet Dreams insets (SlimMetrics.expanded*)
    // land in the same place on every iPhone.
    .contentMargins(.horizontal, SlimMetrics.expandedMargin, for: .expanded)
}

/// Gray "Tap to update" overlay on each expanded region before the renewal deadline.
private struct SlimRenewalOverlay: View {
    let show: Bool
    var showText: Bool = false

    var body: some View {
        ZStack {
            Color.gray.opacity(0.9)
            if showText {
                Text("Tap to update")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .opacity(show ? 1 : 0)
    }
}

// MARK: - Lock screen overlays

/// Red card-sized overlay while Loop has not reported in 15+ minutes.
/// Same as the Standard card's.
private struct NotLoopingCardOverlay: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(uiColor: UIColor.systemRed).opacity(0.85))

                VStack(spacing: 4) {
                    Text("Not Looping")
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .tracking(1.5)

                    if let sensorState = snapshot.cgmSensorState {
                        Text("CGM: \(sensorState)")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 12)
            }
        }
    }
}

/// Gray card-sized "Tap to update" overlay shown before the renewal deadline.
/// Same as the Standard card's.
private struct RenewalCardOverlay: View {
    let show: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.gray.opacity(0.9))

            Text("Tap to update")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
        }
        .opacity(show ? 1 : 0)
    }
}

// MARK: - Slim lock screen view

/// Measurements of the Sweet Dreams card this layout reproduces, taken from
/// iPhone screenshots at 3 px per point.
private enum SlimMetrics {
    static let horizontalPadding: CGFloat = 16
    static let verticalPadding: CGFloat = 12
    /// Gap between BG, arrow and the small value.
    static let leftSpacing: CGFloat = 8

    static let glucoseFont = Font.system(size: 34, weight: .bold)
    static let smallValueFont = Font.system(size: 20, weight: .semibold)
    static let topRightFont = Font.system(size: 17, weight: .regular)
    static let detailFont = Font.system(size: 13, weight: .semibold)
    static let detailOpacity: Double = 0.85
    static let detailSeparator = " · "

    /// Compact and minimal Dynamic Island text.
    static let islandFont = Font.system(size: 14.5, weight: .medium)

    /// Optional sparkline in the card's middle: as tall as the BG line.
    static let lockScreenGraphHeight: CGFloat = 40
    static let lockScreenGraphGap: CGFloat = 8

    // Expanded Dynamic Island, measured from the island's edges (374 pt wide).

    /// Side margin of every expanded region; the graph's plot starts here.
    static let expandedMargin: CGFloat = 18
    /// Extra inset of the top row, the bottom bar and the graph's right edge.
    static let expandedTopLeadingInset: CGFloat = 8
    static let expandedTopTrailingInset: CGFloat = 10
    static let expandedBottomInset: CGFloat = 10

    static let expandedFont = Font.system(size: 17, weight: .semibold)
    static let expandedSpacing: CGFloat = 5.5
    static let expandedIconSpacing: CGFloat = 8

    static let expandedGraphHeight: CGFloat = 48
    static let expandedGraphToBar: CGFloat = 7

    static let barFont = Font.system(size: 13, weight: .semibold)
    static let barFill = Color.white.opacity(0.14)
    static let barHorizontalPadding: CGFloat = 16
    static let barVerticalPadding: CGFloat = 7

    /// Sweet Dreams chart: last 25 minutes, labels and lines in gray.
    static let chartWindow: TimeInterval = 25 * 60
    static let chartLineColor = Color.blue
    static let chartLabelColor = Color.white.opacity(0.8)
    static let chartGridColor = Color.white.opacity(0.18)
}

/// One-row card: BG, arrow and a small value on the left; a time and a
/// detail line on the right. Which data fills each slot is set in Settings.
struct SlimLockScreenView: View {
    let state: GlucoseLiveActivityAttributes.ContentState

    var body: some View {
        let s = state.snapshot
        let slots = LAAppGroupSettings.slimLockScreenSlots()
        let clock24h = LAAppGroupSettings.slimClock24h()

        HStack(alignment: .center, spacing: 0) {
            HStack(alignment: .center, spacing: SlimMetrics.leftSpacing) {
                Text(LAFormat.glucose(s))
                    .font(SlimMetrics.glucoseFont)
                    .layoutPriority(2)

                Text(LAFormat.trendArrow(s))
                    .font(SlimMetrics.glucoseFont)
                    .layoutPriority(2)

                if !slots[0].isEmpty {
                    (Text("(") + slimText(slots[0], s, unitSpacing: " ", clock24h: clock24h) + Text(")"))
                        .font(SlimMetrics.smallValueFont)
                        .minimumScaleFactor(0.6)
                }
            }
            .foregroundStyle(.white)
            .lineLimit(1)
            .layoutPriority(1)

            if LAAppGroupSettings.lockScreenGraph() {
                LoopFollowSparkline(readings: slimGraphReadings(s), unit: s.unit)
                    .frame(maxWidth: .infinity)
                    .frame(height: SlimMetrics.lockScreenGraphHeight)
                    .padding(.horizontal, SlimMetrics.lockScreenGraphGap)
            } else {
                Spacer(minLength: 8)
            }

            VStack(alignment: .trailing, spacing: 0) {
                if !slots[1].isEmpty {
                    slimText(slots[1], s, unitSpacing: " ", clock24h: clock24h)
                        .font(SlimMetrics.topRightFont)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.trailing)
                }
                if let detail = slimJoined([slots[2], slots[3]], s,
                                           separator: SlimMetrics.detailSeparator,
                                           unitSpacing: " ", clock24h: clock24h)
                {
                    detail
                        .font(SlimMetrics.detailFont)
                        .foregroundStyle(.white.opacity(SlimMetrics.detailOpacity))
                        .multilineTextAlignment(.trailing)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, SlimMetrics.horizontalPadding)
        .padding(.vertical, SlimMetrics.verticalPadding)
        .overlay(NotLoopingCardOverlay(snapshot: s))
        .overlay(RenewalCardOverlay(show: s.showRenewalOverlay))
    }
}

// MARK: - Slim Dynamic Island (compact)

/// "87 (-4)": BG and the chosen value in parentheses.
private struct SlimCompactLeadingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            Text("⚠️")
                .font(.system(size: 14))
        } else if LAAppGroupSettings.slimCompactArrow() {
            // Full size always: the arrow drops out when BG, arrow and value don't fit.
            ViewThatFits(in: .horizontal) {
                text(arrow: true)
                text(arrow: false)
            }
        } else {
            text(arrow: false)
        }
    }

    private func text(arrow: Bool) -> some View {
        slimCompactLeadingText(snapshot, arrow: arrow)
            .font(SlimMetrics.islandFont)
            .foregroundStyle(.white)
            .lineLimit(1)
    }
}

/// "72g 2.4U": the two chosen values, units attached.
private struct SlimCompactTrailingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            Text("Not Looping")
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else {
            let slots = LAAppGroupSettings.slimDynamicIslandSlots()
            if let text = slimJoined([slots[1], slots[2]], snapshot, separator: " ", unitSpacing: "",
                                     clock24h: LAAppGroupSettings.slimClock24h())
            {
                text
                    .font(SlimMetrics.islandFont)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
            }
        }
    }
}

private func slimCompactLeadingText(_ s: GlucoseSnapshot, arrow: Bool) -> Text {
    let slot = LAAppGroupSettings.slimDynamicIslandSlots()[0]
    var glucose = Text(LAFormat.glucose(s))
    if arrow {
        glucose = glucose + Text(" ") + Text(LAFormat.trendArrow(s))
    }
    guard !slot.isEmpty else { return glucose }
    return glucose + Text(" (")
        + slimText(slot, s, unitSpacing: "", clock24h: LAAppGroupSettings.slimClock24h())
        + Text(")")
}

/// The small circle (or the attached end of the island) when two activities run.
private struct SlimMinimalView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            Text("⚠️")
                .font(.system(size: 12))
        } else {
            Text(LAFormat.glucose(snapshot))
                .font(SlimMetrics.islandFont)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

// MARK: - Slim Dynamic Island (expanded)

// The expanded island reuses the lock screen's slots: the top row shows the
// value next to the arrow and the top-right time; the bottom bar shows the
// two bottom-right values.

/// "72 → (-5)".
private struct SlimExpandedLeadingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        let slot = LAAppGroupSettings.slimLockScreenSlots()[0]

        HStack(alignment: .center, spacing: SlimMetrics.expandedSpacing) {
            if snapshot.isNotLooping {
                Text("⚠️ Not Looping")
            } else {
                Text(LAFormat.glucose(snapshot))
                Text(LAFormat.trendArrow(snapshot))
            }
            if !snapshot.isNotLooping, !slot.isEmpty {
                Text("(") + slimText(slot, snapshot, unitSpacing: " ", clock24h: LAAppGroupSettings.slimClock24h()) + Text(")")
            }
        }
        .font(SlimMetrics.expandedFont)
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.leading, SlimMetrics.expandedTopLeadingInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "0:33" and a timer symbol when the slot is a reading time.
private struct SlimExpandedTrailingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        let slot = snapshot.isNotLooping ? SlimSlotOption.empty : LAAppGroupSettings.slimLockScreenSlots()[1]

        HStack(alignment: .center, spacing: SlimMetrics.expandedIconSpacing) {
            if !slot.isEmpty {
                slimText(slot, snapshot, unitSpacing: " ", clock24h: LAAppGroupSettings.slimClock24h())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.trailing)
            }
            if slot == .timeSinceReading || slot == .timeUntilNextReading {
                Image(systemName: "timer")
                    .foregroundStyle(.white)
            }
        }
        .font(SlimMetrics.expandedFont)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.trailing, SlimMetrics.expandedTopTrailingInset)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// Graph above a rounded bar: "On board ... 2.4 U · 80 g".
private struct SlimExpandedBottomView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        let slots = LAAppGroupSettings.slimLockScreenSlots()
        let label = LAAppGroupSettings.slimIslandLabel()

        VStack(spacing: SlimMetrics.expandedGraphToBar) {
            ExpandedIslandGraph(snapshot: snapshot, height: SlimMetrics.expandedGraphHeight,
                                trailingInset: SlimMetrics.expandedBottomInset)

            let values: Text? = snapshot.isNotLooping
                ? Text("Loop has not reported in 15+ minutes")
                : slimJoined([slots[2], slots[3]], snapshot,
                             separator: SlimMetrics.detailSeparator,
                             unitSpacing: " ", clock24h: LAAppGroupSettings.slimClock24h())
            if !label.isEmpty || values != nil {
                HStack(spacing: 8) {
                    if !label.isEmpty, !snapshot.isNotLooping {
                        Text(label)
                    }
                    Spacer(minLength: 0)
                    if let values {
                        values
                            .multilineTextAlignment(.trailing)
                    }
                }
                .font(SlimMetrics.barFont)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, SlimMetrics.barHorizontalPadding)
                .padding(.vertical, SlimMetrics.barVerticalPadding)
                .background(Capsule().fill(SlimMetrics.barFill))
                .padding(.horizontal, SlimMetrics.expandedBottomInset)
            }
        }
    }
}

// MARK: - Standard graph

/// Full-width sparkline under the Standard card's top row, when Graph is on.
struct StandardGraphRow: View {
    let snapshot: GlucoseSnapshot

    /// Short enough to keep the card under the system's 160 pt height limit.
    private static let height: CGFloat = 32

    var body: some View {
        if LAAppGroupSettings.lockScreenGraph() {
            LoopFollowSparkline(readings: slimGraphReadings(snapshot), unit: snapshot.unit)
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
        }
    }
}

// MARK: - Expanded island graph

/// The expanded island's graph in the style picked in Settings; nothing when Off.
private struct ExpandedIslandGraph: View {
    let snapshot: GlucoseSnapshot
    let height: CGFloat
    var trailingInset: CGFloat = 0

    var body: some View {
        switch LAAppGroupSettings.islandGraphStyle() {
        case .off:
            EmptyView()
        case .loopFollow:
            LoopFollowSparkline(readings: slimGraphReadings(snapshot), unit: snapshot.unit)
                .frame(height: height)
                .padding(.trailing, trailingInset)
        case .sweetDreams:
            SweetDreamsChart(readings: slimGraphReadings(snapshot), unit: snapshot.unit)
                .frame(height: height)
                .padding(.trailing, trailingInset)
        }
    }
}

/// Graph at the top of the Standard expanded island's bottom region.
struct StandardIslandGraphRow: View {
    let snapshot: GlucoseSnapshot

    /// Short enough to keep the expanded island under the system's 160 pt height limit.
    private static let height: CGFloat = 36

    var body: some View {
        if LAAppGroupSettings.islandGraphStyle() != .off {
            ExpandedIslandGraph(snapshot: snapshot, height: Self.height)
                .padding(.bottom, 4)
        }
    }
}

// MARK: - Slim graphs

private extension LARecentReadings.Reading {
    init(snapshot: GlucoseSnapshot) {
        self.init(date: snapshot.updatedAt.timeIntervalSince1970, mgdl: snapshot.glucose)
    }
}

/// Saved readings plus the one on screen, oldest first. Saving the one on
/// screen keeps the history filling in while LF Hub sends the updates.
private func slimGraphReadings(_ s: GlucoseSnapshot) -> [LARecentReadings.Reading] {
    let current = LARecentReadings.Reading(snapshot: s)
    LARecentReadings.merge([current])
    return LARecentReadings.combine(LARecentReadings.load(), [current])
}

/// BG in the user's unit, for graph positions and labels.
private func graphValue(_ mgdl: Double, _ unit: GlucoseSnapshot.Unit) -> Double {
    unit == .mmol ? GlucoseConversion.toMmol(mgdl) : mgdl
}

/// The Apple Watch rectangular complication's sparkline: up to 3 hours,
/// Catmull-Rom segments colored by BG over a fading gradient fill, the line
/// thickening and brightening toward now, dotted guides with labels on the
/// right. The phone has room the watch lacks, so the line spans the full
/// width and only its first few points fade in.
private struct LoopFollowSparkline: View {
    let readings: [LARecentReadings.Reading]
    let unit: GlucoseSnapshot.Unit

    private static let window: TimeInterval = 3 * 3600
    /// Labels sit in a 28 pt trailing-aligned frame centered 16 pt from the
    /// right; the line stops 22 pt from the right to clear them.
    private static let rightInset: CGFloat = 22
    private static let topInset: CGFloat = 6
    private static let bottomInset: CGFloat = 4

    private var points: [LARecentReadings.Reading] {
        guard let newest = readings.last?.date else { return [] }
        return readings.filter { $0.date >= newest - Self.window }
    }

    /// Y range from every point drawn, padded by 2 mg/dL.
    private var range: (min: Double, max: Double) {
        let values = points.map(\.mgdl)
        let pad = 2.0
        return (graphValue((values.min() ?? 40) - pad, unit), graphValue((values.max() ?? 300) + pad, unit))
    }

    /// Up to 4 round values inside the range.
    private var ticks: [Double] {
        let r = range
        let span = r.max - r.min
        guard span > 0 else { return [] }
        let step: Double
        if unit == .mmol {
            step = span <= 1.5 ? 0.5 : span <= 3 ? 1 : span <= 6 ? 2 : 4
        } else {
            step = span <= 20 ? 5 : span <= 50 ? 10 : span <= 100 ? 20 : 40
        }
        var result: [Double] = []
        var v = (r.min / step).rounded(.up) * step
        while v <= r.max, result.count < 4 {
            result.append(v)
            v += step
        }
        return result
    }

    private func tickLabel(_ v: Double) -> String {
        unit == .mmol && v.rounded() != v ? String(format: "%.1f", v) : String(format: "%.0f", v)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let chartH = h - Self.topInset - Self.bottomInset
            let sparkW = w - Self.rightInset
            let pts = points
            let r = range
            let end = pts.last?.date ?? 0
            // Under 3 hours of history still fills the width.
            let start = pts.first?.date ?? end - Self.window

            let screen: [CGPoint] = pts.map { p in
                CGPoint(x: Self.x(p.date, start: start, end: end, width: sparkW),
                        y: Self.topInset + Self.y(graphValue(p.mgdl, unit), min: r.min, max: r.max, height: chartH))
            }

            ZStack {
                ForEach(ticks, id: \.self) { value in
                    let y = Self.topInset + Self.y(value, min: r.min, max: r.max, height: chartH)

                    Path { path in
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: w, y: y))
                    }
                    .stroke(style: StrokeStyle(lineWidth: 0.3, dash: [1, 3]))
                    .foregroundColor(.secondary.opacity(0.15))

                    Text(tickLabel(value))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary.opacity(0.6))
                        .frame(width: 28, alignment: .trailing)
                        .position(x: w - 16, y: y)
                }

                if screen.count >= 2 {
                    ForEach(0 ..< (screen.count - 1), id: \.self) { i in
                        let t = Double(i) / Double(max(screen.count - 2, 1))
                        let lineWidth = 0.8 + t * 1.2
                        let opacity = 0.35 + 0.65 * min(t * 1.4, 1.0)
                        let color = LACardColor.loopFollowColor((pts[i].mgdl + pts[i + 1].mgdl) / 2, unit: unit)

                        Self.segmentFill(screen, i, bottom: Self.topInset + chartH)
                            .fill(LinearGradient(colors: [color.opacity(0.60), color.opacity(0.05)],
                                                 startPoint: .top, endPoint: .bottom))

                        Self.segment(screen, i)
                            .stroke(color.opacity(opacity),
                                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt, lineJoin: .round))
                    }
                }
            }
        }
        // A short version of the complication's left fade.
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .white, location: 0.12),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        )
    }

    // MARK: Geometry

    private static func x(_ date: TimeInterval, start: TimeInterval, end: TimeInterval, width: CGFloat) -> CGFloat {
        let total = end - start
        guard total > 0 else { return 0 }
        return max(0, min(width, CGFloat((date - start) / total) * width))
    }

    private static func y(_ value: Double, min lo: Double, max hi: Double, height: CGFloat) -> CGFloat {
        guard hi > lo else { return height / 2 }
        let clamped = Swift.min(Swift.max(value, lo), hi)
        return height * (1 - CGFloat((clamped - lo) / (hi - lo)))
    }

    /// Catmull-Rom control points for the curve from points[i] to points[i + 1].
    private static func controls(_ p: [CGPoint], _ i: Int) -> (CGPoint, CGPoint, CGPoint, CGPoint) {
        let p0 = p[max(i - 1, 0)]
        let p1 = p[i]
        let p2 = p[min(i + 1, p.count - 1)]
        let p3 = p[min(i + 2, p.count - 1)]
        let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
        let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
        return (p1, p2, c1, c2)
    }

    private static func segment(_ p: [CGPoint], _ i: Int) -> Path {
        Path { path in
            let (p1, p2, c1, c2) = controls(p, i)
            path.move(to: p1)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
    }

    private static func segmentFill(_ p: [CGPoint], _ i: Int, bottom: CGFloat) -> Path {
        Path { path in
            let (p1, p2, c1, c2) = controls(p, i)
            path.move(to: p1)
            path.addCurve(to: p2, control1: c1, control2: c2)
            path.addLine(to: CGPoint(x: p2.x, y: bottom))
            path.addLine(to: CGPoint(x: p1.x, y: bottom))
            path.closeSubpath()
        }
    }
}

/// Sweet Dreams' chart: blue line over the last 25 minutes, dashed time marks
/// every 5 minutes from the first reading's minute, BG labels on the right.
private struct SweetDreamsChart: View {
    let readings: [LARecentReadings.Reading]
    let unit: GlucoseSnapshot.Unit

    private struct Point: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    private var points: [Point] {
        guard let newest = readings.last?.date else { return [] }
        return readings.filter { $0.date >= newest - SlimMetrics.chartWindow - 10 }
            .map { Point(date: Date(timeIntervalSince1970: $0.date), value: graphValue($0.mgdl, unit)) }
    }

    /// Whole minutes, 5 apart, after the first reading's minute.
    private func marks(from start: Date, to end: Date) -> [Date] {
        let first = (start.timeIntervalSince1970 / 60).rounded(.down) * 60 + 5 * 60
        return stride(from: first, through: end.timeIntervalSince1970, by: 5 * 60).map { Date(timeIntervalSince1970: $0) }
    }

    private static let dash = StrokeStyle(lineWidth: 0.5, dash: [2, 2])

    var body: some View {
        let pts = points
        if let start = pts.first?.date, let end = pts.last?.date, end > start {
            let span = end.timeIntervalSince(start)
            Chart(pts) { p in
                LineMark(x: .value("Time", p.date), y: .value("BG", p.value))
                    .foregroundStyle(SlimMetrics.chartLineColor)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            .chartXScale(domain: start ... end)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: marks(from: start, to: end)) { value in
                    AxisGridLine(stroke: Self.dash)
                        .foregroundStyle(SlimMetrics.chartGridColor)
                    AxisTick(length: .label, stroke: Self.dash)
                        .foregroundStyle(SlimMetrics.chartGridColor)
                    AxisValueLabel {
                        // A label too close to the right end would run into the BG labels.
                        if let date = value.as(Date.self), date.timeIntervalSince(start) / span <= 0.87 {
                            Text(date, format: .dateTime.hour().minute())
                                .font(.caption2)
                                .foregroundStyle(SlimMetrics.chartLabelColor)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(SlimMetrics.chartGridColor)
                    AxisValueLabel()
                        .font(.caption2)
                        .foregroundStyle(SlimMetrics.chartLabelColor)
                }
            }
        } else {
            Color.clear
        }
    }
}

// MARK: - Slim formatting

/// Text for one Slim slot. Reading-time slots tick on their own between updates.
/// - Parameter unitSpacing: " " on the lock screen ("2.7 U"), "" in the Dynamic Island ("2.4U").
private func slimText(_ slot: SlimSlotOption, _ s: GlucoseSnapshot, unitSpacing: String, clock24h: Bool) -> Text {
    switch slot {
    case let .metric(option):
        Text(SlimFormat.metric(option, s, unitSpacing: unitSpacing))
    case .timeSinceReading:
        Text(s.updatedAt, style: .timer)
    case .timeUntilNextReading:
        Text(timerInterval: s.updatedAt ... s.updatedAt.addingTimeInterval(SlimFormat.readingInterval),
             countsDown: true)
    case .readingTime:
        Text(SlimFormat.clock(s.updatedAt, clock24h: clock24h))
    }
}

/// Non-empty slots joined by the separator, or nil when every slot is empty.
private func slimJoined(_ slots: [SlimSlotOption], _ s: GlucoseSnapshot, separator: String,
                        unitSpacing: String, clock24h: Bool) -> Text?
{
    let parts = slots.filter { !$0.isEmpty }.map { slimText($0, s, unitSpacing: unitSpacing, clock24h: clock24h) }
    guard let first = parts.first else { return nil }
    return parts.dropFirst().reduce(first) { $0 + Text(separator) + $1 }
}

private enum SlimFormat {
    /// CGM readings arrive every 5 minutes; "Time until next reading" counts down
    /// from the last reading plus this and holds at 0:00 if the next one is late.
    static let readingInterval: TimeInterval = 300

    /// A metric with its unit. Values without a unit, and missing values, use the
    /// same text as the Standard grid.
    static func metric(_ option: LiveActivitySlotOption, _ s: GlucoseSnapshot, unitSpacing: String) -> String {
        func unit(_ value: String, _ unit: String) -> String {
            value + unitSpacing + unit
        }
        switch option {
        case .iob:
            guard s.iob != nil else { return LAFormat.iob(s) }
            return unit(LAFormat.iob(s), "U")
        case .cob:
            guard s.cob != nil else { return LAFormat.cob(s) }
            return unit(LAFormat.cob(s), "g")
        case .recBolus:
            guard let v = s.recBolus else { return LAFormat.recBolus(s) }
            return unit(String(format: "%.2f", v), "U")
        case .tdd:
            guard let v = s.tdd else { return LAFormat.tdd(s) }
            return unit(String(format: "%.1f", v), "U")
        case .pump:
            guard let v = s.pumpReservoirU else { return unit("50+", "U") }
            return unit("\(Int(round(v)))", "U")
        case .carbRatio:
            guard let v = s.carbRatio, v > 0 else { return LAFormat.carbRatio(s) }
            return unit(String(format: "%.0f", v), "g")
        case .carbsToday:
            guard let v = s.carbsToday else { return LAFormat.carbsToday(s) }
            return unit("\(Int(round(v)))", "g")
        default:
            return slotFormattedValue(option: option, snapshot: s)
        }
    }

    private static let clock12Formatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = .current
        df.timeZone = .current
        df.dateFormat = "h:mm a"
        return df
    }()

    private static let clock24Formatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = .current
        df.timeZone = .current
        df.dateFormat = "HH:mm"
        return df
    }()

    /// "2:49 PM" or "14:49".
    static func clock(_ date: Date, clock24h: Bool) -> String {
        (clock24h ? clock24Formatter : clock12Formatter).string(from: date)
    }
}

// MARK: - Card color

/// Lock screen card background for both styles: LoopFollow's BG colors, or
/// dark and see-through when Card color is off.
enum LACardColor {
    /// Dark, see-through card, as Sweet Dreams has.
    static let off = Color.black.opacity(0.2)

    static func tint(for snapshot: GlucoseSnapshot) -> Color {
        guard LAAppGroupSettings.cardColor() else { return off }
        return loopFollowColor(snapshot.glucose, unit: snapshot.unit).opacity(opacity(for: snapshot))
    }

    /// LoopFollow's BG color, as on the main screen and the watch: the hue
    /// scale when "Dynamic BG Color" is on, otherwise green in range, yellow
    /// high, red low.
    static func loopFollowColor(_ mgdl: Double, unit: GlucoseSnapshot.Unit) -> Color {
        if LAAppGroupSettings.dynamicBGColor() {
            return laDynamicColor(mgdl)
        }
        let t = LAAppGroupSettings.thresholdsMgdl()
        switch GlucoseBand.of(mgdl, low: t.low, high: t.high, mmol: unit == .mmol) {
        case .high: return .yellow
        case .low: return .red
        case .inRange: return .green
        }
    }

    /// The Standard card's opacity: stronger the further BG is outside the range.
    private static func opacity(for snapshot: GlucoseSnapshot) -> Double {
        let mgdl = snapshot.glucose
        let t = LAAppGroupSettings.thresholdsMgdl()
        let low = t.low
        let high = t.high

        switch GlucoseBand.of(mgdl, low: low, high: high, mmol: snapshot.unit == .mmol) {
        case .low:
            let raw = 0.48 + (0.85 - 0.48) * ((low - mgdl) / max(low - GlucoseThresholds.veryLow, 1))
            return min(max(raw, 0.48), 0.85)
        case .high:
            let raw = 0.44 + (0.85 - 0.44) * ((mgdl - high) / max(324.0 - high, 1))
            return min(max(raw, 0.44), 0.85)
        case .inRange:
            return 0.36
        }
    }
}

/// Same hue scale as the app's and the watch's `bgDynamicColor`:
/// low (55 or below) red, target (100) green, high (220 or above) purple.
private func laDynamicColor(_ bg: Double) -> Color {
    let low = 55.0
    let target = 100.0
    let high = 220.0

    let redHue = 0.0 / 360.0
    let greenHue = 120.0 / 360.0
    let purpleHue = 270.0 / 360.0

    let hue: Double
    if bg <= low {
        hue = redHue
    } else if bg >= high {
        hue = purpleHue
    } else if bg <= target {
        hue = redHue + (bg - low) / (target - low) * (greenHue - redHue)
    } else {
        hue = greenHue + (bg - target) / (high - target) * (purpleHue - greenHue)
    }

    return Color(hue: hue, saturation: 0.6, brightness: 0.9)
}
