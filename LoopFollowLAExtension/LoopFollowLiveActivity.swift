// LoopFollow
// LoopFollowLiveActivity.swift

import ActivityKit
import Charts
import SwiftUI
import WidgetKit

/// Builds the shared Dynamic Island content used by the Live Activity widget.
private func makeDynamicIsland(context: ActivityViewContext<GlucoseLiveActivityAttributes>) -> DynamicIsland {
    let slim = LAAppGroupSettings.style() == .slim
    let snapshot = context.state.snapshot
    let island = DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
            Link(destination: URL(string: "\(AppGroupID.urlScheme)://la-tap")!) {
                Group {
                    if slim, !snapshot.isNotLooping {
                        SlimExpandedLeadingView(snapshot: snapshot)
                    } else {
                        DynamicIslandLeadingView(snapshot: snapshot)
                    }
                }
                .overlay(RenewalOverlayView(show: snapshot.showRenewalOverlay))
            }
            .id(context.state.seq)
        }
        DynamicIslandExpandedRegion(.trailing) {
            Link(destination: URL(string: "\(AppGroupID.urlScheme)://la-tap")!) {
                Group {
                    if slim, !snapshot.isNotLooping {
                        SlimExpandedTrailingView(snapshot: snapshot)
                    } else {
                        DynamicIslandTrailingView(snapshot: snapshot)
                    }
                }
                .overlay(RenewalOverlayView(show: snapshot.showRenewalOverlay))
            }
            .id(context.state.seq)
        }
        DynamicIslandExpandedRegion(.bottom) {
            Link(destination: URL(string: "\(AppGroupID.urlScheme)://la-tap")!) {
                Group {
                    if slim, !snapshot.isNotLooping {
                        SlimExpandedBottomView(snapshot: snapshot)
                    } else {
                        DynamicIslandBottomView(snapshot: snapshot)
                    }
                }
                .overlay(RenewalOverlayView(show: snapshot.showRenewalOverlay, showText: true))
            }
            .id(context.state.seq)
        }
    } compactLeading: {
        if slim {
            SlimCompactLeadingView(snapshot: snapshot)
                .id(context.state.seq)
        } else {
            DynamicIslandCompactLeadingView(snapshot: snapshot)
                .id(context.state.seq)
        }
    } compactTrailing: {
        if slim {
            SlimCompactTrailingView(snapshot: snapshot)
                .id(context.state.seq)
        } else {
            DynamicIslandCompactTrailingView(snapshot: snapshot)
                .id(context.state.seq)
        }
    } minimal: {
        if slim {
            SlimMinimalView(snapshot: snapshot)
                .id(context.state.seq)
        } else {
            DynamicIslandMinimalView(snapshot: snapshot)
                .id(context.state.seq)
        }
    }
    // Slim keeps the system's neutral keyline, as Sweet Dreams does.
    .keylineTint(slim ? nil : LAColors.keyline(for: snapshot).opacity(0.75))

    // Slim sets its own side margins so the measured Sweet Dreams insets
    // (SlimMetrics.expanded*) land in the same place on every iPhone.
    return slim ? island.contentMargins(.horizontal, SlimMetrics.expandedMargin, for: .expanded) : island
}

// MARK: - Live Activity widget

/// Single widget for the Live Activity. Enables the supplemental `.small` family
/// (CarPlay Dashboard / Watch Smart Stack) and routes the lock screen layout via
/// `LockScreenFamilyAdaptiveView`.
struct LoopFollowLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GlucoseLiveActivityAttributes.self) { context in
            LockScreenFamilyAdaptiveView(state: context.state,
                                         hubStopped: context.isStale && context.state.reason == "hub")
                .id(context.state.seq)
                .background(
                    LALivenessMarker(
                        seq: context.state.seq,
                        producedAt: context.state.producedAt
                    )
                )
                .activitySystemActionForegroundColor(.white)
                .contentMargins(.all, 0)
                .widgetURL(URL(string: "\(AppGroupID.urlScheme)://la-tap")!)
        } dynamicIsland: { context in
            makeDynamicIsland(context: context)
        }
        .supplementalActivityFamilies([.small])
    }
}

// MARK: - Family-adaptive wrapper (Lock Screen / CarPlay / Watch Smart Stack)

/// Reads the activityFamily environment value and routes to the appropriate layout.
/// - `.small` → CarPlay Dashboard & Watch Smart Stack
/// - everything else → full lock screen layout
private struct LockScreenFamilyAdaptiveView: View {
    let state: GlucoseLiveActivityAttributes.ContentState
    /// The last update came from LF Hub and the activity is past its stale date,
    /// which the hub sets 15 minutes after each update: the hub has stopped sending.
    let hubStopped: Bool

    @Environment(\.activityFamily) private var activityFamily

    var body: some View {
        // Keep the Slim graphs' history filling in while LF Hub sends the updates.
        let _ = LARecentReadings.merge([LARecentReadings.Reading(snapshot: state.snapshot)])

        if activityFamily == .small {
            SmallFamilyView(snapshot: state.snapshot)
                .overlay(alignment: .bottom) { if hubStopped { NotUpdatingBadge(compact: true) } }
                .activityBackgroundTint(Color.black.opacity(0.25))
        } else if LAAppGroupSettings.style() == .slim {
            SlimLockScreenView(state: state)
                .overlay(alignment: .bottom) { if hubStopped { NotUpdatingBadge(compact: false).padding(.bottom, 2) } }
                .activityBackgroundTint(LAAppGroupSettings.slimCardColor()
                    ? LAColors.slimTint(for: state.snapshot)
                    : SlimMetrics.backgroundTint)
        } else {
            LockScreenLiveActivityView(state: state)
                .overlay(alignment: .bottom) { if hubStopped { NotUpdatingBadge(compact: false).padding(.bottom, 4) } }
                .activityBackgroundTint(LAColors.backgroundTint(for: state.snapshot))
        }
    }
}

// MARK: - Small family view (CarPlay Dashboard + Watch Smart Stack)

private struct SmallFamilyView: View {
    let snapshot: GlucoseSnapshot

    /// Unit label for the right slot — ISF appends "/U", other glucose slots
    /// use the plain glucose unit, non-glucose slots return nil.
    private func rightSlotUnitLabel(for slot: LiveActivitySlotOption) -> String? {
        guard slot.isGlucoseUnit else { return nil }
        if slot == .isf { return snapshot.unit.displayName + "/U" }
        return snapshot.unit.displayName
    }

    var body: some View {
        let rightSlot = LAAppGroupSettings.smallWidgetSlot()

        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(LAFormat.glucose(snapshot))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(LAColors.keyline(for: snapshot))

                    Text(LAFormat.trendArrow(snapshot))
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundStyle(LAColors.keyline(for: snapshot))
                }

                Text("\(LAFormat.delta(snapshot)) \(snapshot.unit.displayName)")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
            }
            .layoutPriority(1)

            Spacer()

            if rightSlot != .none {
                if let unitLabel = rightSlotUnitLabel(for: rightSlot) {
                    // Use ViewThatFits so the unit label appears on surfaces with
                    // enough vertical space (CarPlay) and is omitted where it doesn't
                    // fit (Watch Smart Stack).
                    ViewThatFits(in: .vertical) {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(rightSlot.gridLabel)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.65))
                            Text(slotFormattedValue(option: rightSlot, snapshot: snapshot))
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(unitLabel)
                                .font(.system(size: 11, weight: .regular, design: .rounded))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(rightSlot.gridLabel)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.65))
                            Text(slotFormattedValue(option: rightSlot, snapshot: snapshot))
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(rightSlot.gridLabel)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.65))
                        Text(slotFormattedValue(option: rightSlot, snapshot: snapshot))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(10)
    }
}

// MARK: - Lock Screen Contract View

private struct LockScreenLiveActivityView: View {
    let state: GlucoseLiveActivityAttributes.ContentState

    var body: some View {
        let s = state.snapshot
        let slotConfig = LAAppGroupSettings.slots()

        VStack(spacing: 6) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(LAFormat.glucose(s))
                            .font(.system(size: 46, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .allowsTightening(true)
                            .layoutPriority(3)

                        Text(LAFormat.trendArrow(s))
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.95))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Text("Delta: \(LAFormat.delta(s))")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Rectangle()
                    .fill(Color.white.opacity(0.20))
                    .frame(width: 1)
                    .padding(.vertical, 8)

                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        SlotView(option: slotConfig[0], snapshot: s)
                        SlotView(option: slotConfig[1], snapshot: s)
                    }
                    HStack(spacing: 12) {
                        SlotView(option: slotConfig[2], snapshot: s)
                        SlotView(option: slotConfig[3], snapshot: s)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            ActiveAdjustmentsView(snapshot: s)

            if let sensorState = s.cgmSensorState {
                Text("CGM: \(sensorState)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            Text(LAAppGroupSettings.showDisplayName()
                ? "\(LAAppGroupSettings.displayName()) — \(LAFormat.updated(s))"
                : "Last Update: \(LAFormat.updated(s))")
                .font(.system(size: 11, weight: .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.65))
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.20), lineWidth: 1)
        )
        .overlay(NotLoopingCardOverlay(snapshot: state.snapshot))
        .overlay(RenewalCardOverlay(show: state.snapshot.showRenewalOverlay))
    }
}

/// Red card-sized overlay while Loop has not reported in 15+ minutes.
/// Shared by the Standard and Slim lock screen cards.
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
/// Shared by the Standard and Slim lock screen cards.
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

    /// Dark, see-through card.
    static let backgroundTint = Color.black.opacity(0.2)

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
    static let expandedAccent = Color.blue

    static let expandedGraphHeight: CGFloat = 48
    static let expandedGraphToBar: CGFloat = 7

    static let barFont = Font.system(size: 13, weight: .semibold)
    static let barFill = Color.white.opacity(0.14)
    static let barHorizontalPadding: CGFloat = 16
    static let barVerticalPadding: CGFloat = 7

    /// Sweet Dreams chart: last 25 minutes, labels and lines in gray.
    static let chartWindow: TimeInterval = 25 * 60
    static let chartLabelColor = Color.white.opacity(0.8)
    static let chartGridColor = Color.white.opacity(0.18)
}

/// One-row card: BG, arrow and a small value on the left; a time and a
/// detail line on the right. Which data fills each slot is set in Settings.
private struct SlimLockScreenView: View {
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

            if LAAppGroupSettings.slimLockScreenGraph() {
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
        } else {
            slimCompactLeadingText(snapshot)
                .font(SlimMetrics.islandFont)
                .foregroundStyle(.white)
                .lineLimit(1)
        }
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

private func slimCompactLeadingText(_ s: GlucoseSnapshot) -> Text {
    let slot = LAAppGroupSettings.slimDynamicIslandSlots()[0]
    let glucose = Text(LAFormat.glucose(s))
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

/// "72 → (-5)", arrow in blue.
private struct SlimExpandedLeadingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        let slot = LAAppGroupSettings.slimLockScreenSlots()[0]

        HStack(alignment: .center, spacing: SlimMetrics.expandedSpacing) {
            Text(LAFormat.glucose(snapshot))
            Text(LAFormat.trendArrow(snapshot))
                .foregroundStyle(SlimMetrics.expandedAccent)
            if !slot.isEmpty {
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

/// "0:33" and a blue timer symbol when the slot is a reading time.
private struct SlimExpandedTrailingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        let slot = LAAppGroupSettings.slimLockScreenSlots()[1]

        HStack(alignment: .center, spacing: SlimMetrics.expandedIconSpacing) {
            if !slot.isEmpty {
                slimText(slot, snapshot, unitSpacing: " ", clock24h: LAAppGroupSettings.slimClock24h())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.trailing)
            }
            if slot == .timeSinceReading || slot == .timeUntilNextReading {
                Image(systemName: "timer")
                    .foregroundStyle(SlimMetrics.expandedAccent)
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
        let readings = slimGraphReadings(snapshot)

        VStack(spacing: SlimMetrics.expandedGraphToBar) {
            Group {
                switch LAAppGroupSettings.slimIslandGraphStyle() {
                case .loopFollow:
                    LoopFollowSparkline(readings: readings, unit: snapshot.unit)
                case .sweetDreams:
                    SweetDreamsChart(readings: readings, unit: snapshot.unit)
                }
            }
            .frame(height: SlimMetrics.expandedGraphHeight)
            .padding(.trailing, SlimMetrics.expandedBottomInset)

            let values = slimJoined([slots[2], slots[3]], snapshot,
                                    separator: SlimMetrics.detailSeparator,
                                    unitSpacing: " ", clock24h: LAAppGroupSettings.slimClock24h())
            if !label.isEmpty || values != nil {
                HStack(spacing: 8) {
                    if !label.isEmpty {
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

// MARK: - Slim graphs

private extension LARecentReadings.Reading {
    init(snapshot: GlucoseSnapshot) {
        self.init(date: snapshot.updatedAt.timeIntervalSince1970, mgdl: snapshot.glucose)
    }
}

/// Saved readings plus the one on screen, oldest first.
private func slimGraphReadings(_ s: GlucoseSnapshot) -> [LARecentReadings.Reading] {
    LARecentReadings.combine(LARecentReadings.load(), [LARecentReadings.Reading(snapshot: s)])
}

/// BG in the user's unit, for graph positions and labels.
private func graphValue(_ mgdl: Double, _ unit: GlucoseSnapshot.Unit) -> Double {
    unit == .mmol ? GlucoseConversion.toMmol(mgdl) : mgdl
}

/// The Apple Watch rectangular complication's sparkline: last 3 hours,
/// Catmull-Rom segments colored by BG over a fading gradient fill, the line
/// thickening and brightening toward now, older data fading out on the left,
/// dotted guides with labels on the right.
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

    /// Y range from the last 2 hours (older data is faded out), padded by 2 mg/dL.
    private var range: (min: Double, max: Double) {
        guard let newest = points.last?.date else { return (graphValue(40, unit), graphValue(300, unit)) }
        let values = points.filter { $0.date >= newest - 2 * 3600 }.map(\.mgdl)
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
            let start = end - Self.window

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
                        let lineWidth = 0.3 + t * 1.7
                        let opacity = min(t * 1.4, 1.0)
                        let color = LAColors.loopFollowColor((pts[i].mgdl + pts[i + 1].mgdl) / 2, unit: unit)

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
        // The complication's aggressive left fade.
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .clear, location: 0.39),
                    .init(color: .white, location: 0.80),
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
                    .foregroundStyle(SlimMetrics.expandedAccent)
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

/// Shown once an activity LF Hub updates is past its stale date: no update arrived in time.
private struct NotUpdatingBadge: View {
    let compact: Bool

    var body: some View {
        Text(compact ? "Not updating" : "Not updating — open LoopFollow")
            .font(.system(size: compact ? 10 : 12, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color(uiColor: UIColor.systemRed).opacity(0.9)))
    }
}

/// Full-size gray overlay shown 30 minutes before the LA renewal deadline.
/// Applied to both the lock screen view and each expanded Dynamic Island region.
private struct RenewalOverlayView: View {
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

private struct MetricBlock: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.80)

            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .allowsTightening(true)
                .layoutPriority(1)
        }
        .frame(maxWidth: 72, alignment: .leading)
    }
}

private func slotFormattedValue(option: LiveActivitySlotOption, snapshot: GlucoseSnapshot) -> String {
    switch option {
    case .none: ""
    case .delta: LAFormat.delta(snapshot)
    case .projectedBG: LAFormat.projected(snapshot)
    case .minMax: LAFormat.minMax(snapshot)
    case .iob: LAFormat.iob(snapshot)
    case .cob: LAFormat.cob(snapshot)
    case .recBolus: LAFormat.recBolus(snapshot)
    case .autosens: LAFormat.autosens(snapshot)
    case .tdd: LAFormat.tdd(snapshot)
    case .basal: LAFormat.basal(snapshot)
    case .pump: LAFormat.pump(snapshot)
    case .pumpBattery: LAFormat.pumpBattery(snapshot)
    case .battery: LAFormat.battery(snapshot)
    case .target: LAFormat.target(snapshot)
    case .isf: LAFormat.isf(snapshot)
    case .carbRatio: LAFormat.carbRatio(snapshot)
    case .sage: LAFormat.age(insertTime: snapshot.sageInsertTime)
    case .cage: LAFormat.age(insertTime: snapshot.cageInsertTime)
    case .iage: LAFormat.age(insertTime: snapshot.iageInsertTime)
    case .carbsToday: LAFormat.carbsToday(snapshot)
    case .override: LAFormat.override(snapshot)
    case .profile: LAFormat.profileName(snapshot)
    }
}

private struct SlotView: View {
    let option: LiveActivitySlotOption
    let snapshot: GlucoseSnapshot

    var body: some View {
        if option == .none {
            Color.clear
                .frame(maxWidth: 72, minHeight: 36, maxHeight: 36)
        } else {
            MetricBlock(label: option.gridLabel, value: slotFormattedValue(option: option, snapshot: snapshot))
        }
    }
}

/// Conditional row showing the active override and/or temp target with a
/// self-ticking countdown. Shared by the lock screen card and the expanded
/// Dynamic Island bottom region; renders nothing when neither is active.
private struct ActiveAdjustmentsView: View {
    let snapshot: GlucoseSnapshot

    /// Above this remaining time the ticker is skipped (name/value only) —
    /// a multi-hour or multi-day countdown reads poorly in the compact row.
    private static let tickerMaxRemaining: TimeInterval = 2 * 3600

    // Ends already in the past are stale data waiting for the next refresh —
    // drop them rather than render a dead 0:00 timer.
    private var overrideEnd: Date? {
        guard let t = snapshot.overrideEndAt, t > Date().timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    private var tempTargetEnd: Date? {
        guard let t = snapshot.tempTargetEndAt, t > Date().timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    /// nil end with a non-nil name means indefinite — keep showing the name;
    /// a timed override whose end has passed is hidden entirely.
    private var overrideName: String? {
        guard let name = snapshot.override else { return nil }
        if snapshot.overrideEndAt != nil, overrideEnd == nil { return nil }
        return name
    }

    private var tempTargetText: String? {
        guard tempTargetEnd != nil else { return nil }
        return LAFormat.tempTargetValue(snapshot)
    }

    var body: some View {
        if overrideName != nil || tempTargetText != nil {
            HStack(spacing: 5) {
                Text("⏱")
                    .font(.system(size: 11))
                if let name = overrideName {
                    Text(name)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .layoutPriority(1)
                    if let end = overrideEnd, end.timeIntervalSinceNow <= Self.tickerMaxRemaining {
                        countdown(to: end)
                    }
                }
                if overrideName != nil, tempTargetText != nil {
                    Text("·")
                        .foregroundStyle(.white.opacity(0.5))
                }
                if let tt = tempTargetText, let end = tempTargetEnd {
                    Text("TT \(tt)")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if end.timeIntervalSinceNow <= Self.tickerMaxRemaining {
                        countdown(to: end)
                    }
                }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.85))
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    @ViewBuilder
    private func countdown(to end: Date) -> some View {
        // Text(timerInterval:) claims flexible width; cap it so the row stays centered.
        Text(timerInterval: Date() ... end, countsDown: true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: end.timeIntervalSinceNow >= 3600 ? 62 : 46, alignment: .leading)
    }
}

// MARK: - Dynamic Island

private struct DynamicIslandLeadingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            Text("⚠️ Not Looping")
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .tracking(1.0)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(LAFormat.glucose(snapshot))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(LAColors.keyline(for: snapshot))
                    Text(LAFormat.trendArrow(snapshot))
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundStyle(LAColors.keyline(for: snapshot))
                }
                Text("\(LAFormat.delta(snapshot)) \(snapshot.unit.displayName)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }
}

private struct DynamicIslandTrailingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            EmptyView()
        } else {
            let slot = LAAppGroupSettings.smallWidgetSlot()
            if slot != .none {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(slot.gridLabel)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.65))
                    Text(slotFormattedValue(option: slot, snapshot: snapshot))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.trailing, 6)
            }
        }
    }
}

private struct DynamicIslandBottomView: View {
    let snapshot: GlucoseSnapshot

    @ViewBuilder
    private var sensorStateText: some View {
        if let sensorState = snapshot.cgmSensorState {
            Text("CGM: \(sensorState)")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    var body: some View {
        if snapshot.isNotLooping {
            VStack(spacing: 2) {
                Text("Loop has not reported in 15+ minutes")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                sensorStateText
            }
        } else {
            VStack(spacing: 2) {
                ActiveAdjustmentsView(snapshot: snapshot)
                sensorStateText
                Text("Updated at: \(LAFormat.updated(snapshot))")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
    }
}

private struct DynamicIslandCompactTrailingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            Text("Not Looping")
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else {
            Text(LAFormat.delta(snapshot))
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.95))
        }
    }
}

private struct DynamicIslandCompactLeadingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            Text("⚠️")
                .font(.system(size: 14))
        } else {
            Text(LAFormat.glucose(snapshot))
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
    }
}

private struct DynamicIslandMinimalView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            Text("⚠️")
                .font(.system(size: 12))
        } else {
            Text(LAFormat.glucose(snapshot))
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
    }
}

// MARK: - Formatting

private enum LAFormat {
    private static let mgdlFormatter: NumberFormatter = {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.maximumFractionDigits = 0
        nf.locale = .current
        return nf
    }()

    private static let mmolFormatter: NumberFormatter = {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.minimumFractionDigits = 1
        nf.maximumFractionDigits = 1
        nf.locale = .current
        return nf
    }()

    private static func formatGlucoseValue(_ mgdl: Double, unit: GlucoseSnapshot.Unit) -> String {
        switch unit {
        case .mgdl:
            return mgdlFormatter.string(from: NSNumber(value: round(mgdl))) ?? "\(Int(round(mgdl)))"
        case .mmol:
            let mmol = GlucoseConversion.toMmol(mgdl)
            return mmolFormatter.string(from: NSNumber(value: mmol)) ?? String(format: "%.1f", mmol)
        }
    }

    static func glucose(_ s: GlucoseSnapshot) -> String {
        formatGlucoseValue(s.glucose, unit: s.unit)
    }

    static func delta(_ s: GlucoseSnapshot) -> String {
        switch s.unit {
        case .mgdl:
            let v = Int(round(s.delta))
            if v == 0 { return "0" }
            return v > 0 ? "+\(v)" : "\(v)"
        case .mmol:
            let mmol = GlucoseConversion.toMmol(s.delta)
            let d = (abs(mmol) < 0.05) ? 0.0 : mmol
            if d == 0 { return mmolFormatter.string(from: 0) ?? "0.0" }
            let formatted = mmolFormatter.string(from: NSNumber(value: abs(d))) ?? String(format: "%.1f", abs(d))
            return d > 0 ? "+\(formatted)" : "-\(formatted)"
        }
    }

    static func trendArrow(_ s: GlucoseSnapshot) -> String {
        switch s.trend {
        case .upFast: "↑↑"
        case .up: "↑"
        case .upSlight: "↗"
        case .flat: "→"
        case .downSlight: "↘︎"
        case .down: "↓"
        case .downFast: "↓↓"
        case .unknown: "–"
        }
    }

    static func iob(_ s: GlucoseSnapshot) -> String {
        guard let v = s.iob else { return "—" }
        return String(format: "%.1f", v)
    }

    static func cob(_ s: GlucoseSnapshot) -> String {
        guard let v = s.cob else { return "—" }
        return String(Int(round(v)))
    }

    static func projected(_ s: GlucoseSnapshot) -> String {
        guard let v = s.projected else { return "—" }
        return formatGlucoseValue(v, unit: s.unit)
    }

    private static let ageFormatter: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        f.unitsStyle = .positional
        f.allowedUnits = [.day, .hour]
        f.zeroFormattingBehavior = [.pad]
        return f
    }()

    static func age(insertTime: TimeInterval) -> String {
        guard insertTime > 0 else { return "—" }
        let secondsAgo = Date().timeIntervalSince1970 - insertTime
        return ageFormatter.string(from: secondsAgo) ?? "—"
    }

    static func recBolus(_ s: GlucoseSnapshot) -> String {
        guard let v = s.recBolus else { return "—" }
        return String(format: "%.2fU", v)
    }

    static func autosens(_ s: GlucoseSnapshot) -> String {
        guard let v = s.autosens else { return "—" }
        return String(format: "%.0f%%", v * 100)
    }

    static func tdd(_ s: GlucoseSnapshot) -> String {
        guard let v = s.tdd else { return "—" }
        return String(format: "%.1fU", v)
    }

    static func basal(_ s: GlucoseSnapshot) -> String {
        s.basalRate.isEmpty ? "—" : s.basalRate
    }

    static func pump(_ s: GlucoseSnapshot) -> String {
        guard let v = s.pumpReservoirU else { return "50+U" }
        return "\(Int(round(v)))U"
    }

    static func pumpBattery(_ s: GlucoseSnapshot) -> String {
        guard let v = s.pumpBattery else { return "—" }
        return String(format: "%.0f%%", v)
    }

    static func battery(_ s: GlucoseSnapshot) -> String {
        guard let v = s.battery else { return "—" }
        return String(format: "%.0f%%", v)
    }

    static func target(_ s: GlucoseSnapshot) -> String {
        guard let low = s.targetLowMgdl, low > 0 else { return "—" }
        let lowStr = formatGlucoseValue(low, unit: s.unit)
        if let high = s.targetHighMgdl, high > 0, abs(high - low) > 0.5 {
            return "\(lowStr)-\(formatGlucoseValue(high, unit: s.unit))"
        }
        return lowStr
    }

    static func isf(_ s: GlucoseSnapshot) -> String {
        guard let v = s.isfMgdlPerU, v > 0 else { return "—" }
        return formatGlucoseValue(v, unit: s.unit)
    }

    static func carbRatio(_ s: GlucoseSnapshot) -> String {
        guard let v = s.carbRatio, v > 0 else { return "—" }
        return String(format: "%.0fg", v)
    }

    static func carbsToday(_ s: GlucoseSnapshot) -> String {
        guard let v = s.carbsToday else { return "—" }
        return "\(Int(round(v)))g"
    }

    static func minMax(_ s: GlucoseSnapshot) -> String {
        guard let mn = s.minBgMgdl, let mx = s.maxBgMgdl else { return "—" }
        return "\(formatGlucoseValue(mn, unit: s.unit))/\(formatGlucoseValue(mx, unit: s.unit))"
    }

    static func override(_ s: GlucoseSnapshot) -> String {
        s.override ?? "—"
    }

    static func tempTargetValue(_ s: GlucoseSnapshot) -> String? {
        guard let tt = s.tempTargetMgdl, tt > 0 else { return nil }
        return formatGlucoseValue(tt, unit: s.unit)
    }

    static func profileName(_ s: GlucoseSnapshot) -> String {
        s.profileName ?? "—"
    }

    private static let hhmmFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = .current
        df.timeZone = .current
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let hhmmssFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = .current
        df.timeZone = .current
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    static func hhmmss(_ date: Date) -> String {
        hhmmssFormatter.string(from: date)
    }

    static func updated(_ s: GlucoseSnapshot) -> String {
        hhmmFormatter.string(from: s.updatedAt)
    }
}

// MARK: - Threshold-driven colors

private enum LAColors {
    private static func band(for snapshot: GlucoseSnapshot, low: Double, high: Double) -> GlucoseBand {
        GlucoseBand.of(snapshot.glucose, low: low, high: high, mmol: snapshot.unit == .mmol)
    }

    static func backgroundTint(for snapshot: GlucoseSnapshot) -> Color {
        let t = LAAppGroupSettings.thresholdsMgdl()

        let color: UIColor = switch band(for: snapshot, low: t.low, high: t.high) {
        case .low: UIColor.systemRed
        case .high: UIColor.systemOrange
        case .inRange: UIColor.systemGreen
        }
        return Color(uiColor: color).opacity(tintOpacity(for: snapshot))
    }

    /// Stronger the further BG is outside the range.
    private static func tintOpacity(for snapshot: GlucoseSnapshot) -> Double {
        let mgdl = snapshot.glucose
        let t = LAAppGroupSettings.thresholdsMgdl()
        let low = t.low
        let high = t.high

        switch band(for: snapshot, low: low, high: high) {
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

    /// Slim card tinted by BG in LoopFollow's colors, with the Standard card's opacity.
    static func slimTint(for snapshot: GlucoseSnapshot) -> Color {
        loopFollowColor(snapshot.glucose, unit: snapshot.unit).opacity(tintOpacity(for: snapshot))
    }

    static func keyline(for snapshot: GlucoseSnapshot) -> Color {
        let t = LAAppGroupSettings.thresholdsMgdl()

        switch band(for: snapshot, low: t.low, high: t.high) {
        case .low:
            return Color(uiColor: UIColor.systemRed)
        case .high:
            return Color(uiColor: UIColor.systemOrange)
        case .inRange:
            return Color(uiColor: UIColor.systemGreen)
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
