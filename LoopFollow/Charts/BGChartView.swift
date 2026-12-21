// LoopFollow
// BGChartView.swift

import Charts
import SwiftUI

/// Shared generator for the light tick emitted when a scrub lands on a new
/// anchor. File-scoped so it stays prepared across ticks instead of being
/// re-created per body evaluation.
private let scrubHaptic = UISelectionFeedbackGenerator()

private enum BGChartConfig {
    /// Tightest pinch-in zoom.
    static let minVisibleSeconds: TimeInterval = 15 * 60
    /// Widest pinch-out zoom.
    static let maxVisibleSeconds: TimeInterval = 24 * 3600
    /// Buttons additionally expose the legacy feature's 2-hour preset.
    static let buttonZoomPresets: [TimeInterval] = [3600, 2 * 3600, 3 * 3600, 6 * 3600, 12 * 3600, 24 * 3600]
    /// Increment used by the magnifying-glass buttons.
    static let buttonZoomFactor = 1.5
    /// Anchor of the geometric grid pinch commits quantize to.
    static let zoomGridBaseSeconds: TimeInterval = 3600
    /// Geometric grid for pinch commits (~4 % per step). Every committed zoom
    /// step re-lays the canvas, so this bounds a halving of the visible window
    /// to roughly 18 re-layouts instead of hundreds.
    static let zoomStepRatio: Double = 1.04
    /// Live pinch previews as a transform; once the stretch drifts past this
    /// ratio a crisp re-layout is committed mid-gesture, bounding distortion.
    static let pinchCommitScaleDrift: Double = 1.25
    /// Render window extends this many visible-windows beyond each visible edge.
    static let renderWindowPadFactor = 1.5
    /// Re-anchor when a visible edge gets within this fraction of a
    /// visible-window of the render window's edge.
    static let renderWindowMarginFactor = 0.5
    /// How far (pt) a one-finger touch may travel and still count as a
    /// stationary press-to-inspect; beyond this the touch becomes a pan.
    static let inspectMovementTolerance: CGFloat = 10
    /// How long after a tap another tap still counts toward a double- or triple-tap.
    static let multiTapWindow: TimeInterval = 0.3
    /// How long (s) a one-finger touch must rest before inspect latches.
    static let inspectHoldDelay: TimeInterval = 0.2
    /// How close the visible window's trailing edge must sit to "now" before
    /// we treat the user as "at the latest data" and resume auto-following.
    static let followEdgeTolerance: TimeInterval = 90
    /// While following, "now" sits at this fraction of the visible window,
    /// leaving room on the right for predictions/cone.
    static let followNowFraction = 0.7
    /// How long after the last navigation in history before a data tick pulls
    /// the chart back to "now".
    static let autoFollowPause: TimeInterval = 5 * 60
    /// Screen-space radius (pt) within which a tap selects a mark.
    static let tapHitRadius: CGFloat = 30
    /// How far (pt) outside a linked pill a tap still opens its treatment.
    static let pillLinkSlop: CGFloat = 8
}

/// For line/area series: the items inside the window plus one beyond each
/// edge, so segments crossing (or spanning) the window survive. Assumes
/// ascending dates.
func chartWindowedLine<T>(_ items: [T], windowStart: Date, windowEnd: Date, date: (T) -> Date) -> [T] {
    guard items.count > 1 else { return items }
    let firstInside = items.firstIndex { date($0) >= windowStart } ?? items.count
    let firstBeyond = items.firstIndex { date($0) > windowEnd } ?? items.count - 1
    let lo = max(firstInside - 1, 0)
    let hi = min(firstBeyond, items.count - 1)
    guard lo <= hi else { return [] }
    return Array(items[lo ... hi])
}

/// Small y-domain headroom keeps the top axis label readable instead of
/// pinning it to the chart edge.
private func chartYDomainUpperBound(_ maxBG: Double) -> Double {
    let clampedMax = max(maxBG, 1)
    let topPadding = max(clampedMax * 0.02, 1)
    return clampedMax + topPadding
}

/// Bottom of an override band: `minSpan` (in mg/dL) below its top edge, so the
/// band is the same height on screen however tall the graph is. Before the plot
/// has been measured (`minSpan` 0), the band's own height on the glucose scale.
private func overrideBandBottom(_ band: BGChartModel.BandRect, minSpan: Double) -> Double {
    minSpan > 0 ? band.yTop - minSpan : band.yBottom
}

struct BGChartView: View {
    enum Config {
        case small
        case main
    }

    let model: BGChartModel
    let config: Config

    /// Remount key. A system-cancelled touch can wedge SwiftUI's gesture graph
    /// for this subtree; bumping this on foregrounding rebuilds the gesture
    /// attachments while BGChartInteraction preserves the viewport.
    @State private var gestureMountEpoch = 0

    /// Treatment opened from a tapped pill on the main chart. Owned here, outside
    /// the remounted subtree, so the sheet survives a foregrounding remount.
    @State private var selectedTreatment: Treatment?

    var body: some View {
        Group {
            if config == .small {
                SmallBGChart(model: model, interaction: model.interaction)
            } else {
                MainBGChart(model: model, interaction: model.interaction, selectedTreatment: $selectedTreatment)
            }
        }
        .id(gestureMountEpoch)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            gestureMountEpoch &+= 1
        }
        .sheet(item: $selectedTreatment) { treatment in
            NavigationStack {
                TreatmentDetailView(treatment: treatment, rootMeal: rootMeal(for: treatment))
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { selectedTreatment = nil }
                        }
                    }
            }
        }
        .modifier(BGReadingDetailSheet(enabled: config != .small)) // Fork: a tapped reading's page
        .modifier(CGMCalibrationDetailSheet(enabled: config != .small)) // Fork: a tapped calibration's details
    }

    private func rootMeal(for treatment: Treatment) -> Treatment? {
        treatment.rootMeal(in: Treatment.rootMealsByFPUID(model.carbs.compactMap(\.detail)))
    }
}

// MARK: - Main chart shell (gestures, transforms, overlays)

/// The interactive BG chart.
///
/// Rendering/interaction strategy: the chart content is
/// laid out ONCE per (data, zoom) change onto a wide fixed-width canvas
/// covering a render window around the visible viewport. Panning translates
/// that canvas with a pure `.offset` transform — the canvas is an Equatable
/// child whose stored properties exclude the pan position, so SwiftUI skips
/// its body during pans and momentum. Zoom is a pure-SwiftUI MagnifyGesture
/// whose live preview is a `.scaleEffect(x:)` stretch anchored under the
/// pinch centroid, committed on a geometric zoom grid. A one-finger press
/// held stationary latches into inspect mode and scrubs a selection that is
/// rendered by a shell overlay (never re-laying the canvas). A tap on a mark
/// shows its pill, and a tap on a pill that links to the Treatments list opens
/// that treatment's details. Double-tap cycles zoom presets.
/// No `.chartScrollableAxes`, no UIKit gesture hacks.
private struct MainBGChart: View {
    @ObservedObject var model: BGChartModel
    @ObservedObject var interaction: BGChartInteraction
    @ObservedObject private var mealReminders = MealReminderCenter.shared // Fork: the meal reminder band
    /// Treatment to show in the detail sheet; the shell owns the sheet.
    @Binding var selectedTreatment: Treatment?

    /// Rendered slice of the domain. The canvas covers only this window
    /// (visible ± `renderWindowPadFactor` viewports), bounding canvas width
    /// and per-layout cost no matter how long the data domain grows.
    @State private var renderWindowStart: Date
    @State private var renderWindowEnd: Date

    init(model: BGChartModel, interaction: BGChartInteraction, selectedTreatment: Binding<Treatment?>) {
        _model = ObservedObject(wrappedValue: model)
        _interaction = ObservedObject(wrappedValue: interaction)
        _selectedTreatment = selectedTreatment
        // Seed the render window around the current viewport so a remount's
        // first frame draws in place.
        let pad = BGChartConfig.renderWindowPadFactor * interaction.visibleSeconds
        _renderWindowStart = State(initialValue: interaction.scrollPosition.addingTimeInterval(-pad))
        _renderWindowEnd = State(initialValue: interaction.scrollPosition.addingTimeInterval(interaction.visibleSeconds + pad))
    }

    /// Plot area of the static axis overlay, in shell coordinates. The
    /// selection overlay uses it for its value-to-pixel maps.
    @State private var plotFrame: CGRect = .zero

    /// Measured size of the visible selection pill (see PillSizePreferenceKey).
    @State private var pillSize: CGSize = .zero

    /// Taps counted for the multi-tap window: one selects, two zoom in, three
    /// zoom out. Counted by hand rather than with chained tap gestures, which
    /// SwiftUI resolves unreliably (a double-tap behind a triple-tap may never fire).
    @State private var pendingTapCount = 0
    @State private var pendingTapLocation: CGPoint?
    @State private var tapResolveWork: DispatchWorkItem?

    /// Override bands are drawn this tall, growing with the text size.
    @ScaledMetric(relativeTo: .caption2) private var overrideBandMinHeight: CGFloat = 22

    /// Fixed pill size, scaled with Dynamic Type.
    @ScaledMetric(relativeTo: .caption) private var scaledPillWidth: CGFloat = 152
    @ScaledMetric(relativeTo: .caption) private var scaledPillHeight: CGFloat = 76

    // Pinch state: live preview stretch plus the anchor captured at pinch
    // start so the zoom stays anchored under the pinch centroid.
    @State private var pinchScale: CGFloat = 1
    @State private var pinchAnchor: (
        visibleAtStart: TimeInterval,
        anchorDate: Date,
        anchorFraction: CGFloat
    )?

    /// Leading edge captured when a one-finger drag transitions into panning.
    @State private var panBaseline: Date?

    /// Date under the user's finger while inspecting, else nil.
    @State private var selection: Date?

    /// Anchor selected by tapping a mark; sticky until the user taps empty
    /// space, taps another mark, or starts a pan/zoom/inspect.
    @State private var tapped: SelectionAnchor?

    /// True once a held press has engaged inspect; from then on finger
    /// movement scrubs the selection instead of panning, until the finger lifts.
    @State private var isInspectLatched = false

    /// Most recent finger location, so the hold timer can place the selection
    /// even if the finger produced no further events after touch-down.
    @State private var lastTouchLocation: CGPoint?

    /// Armed at touch-down; fires after `inspectHoldDelay` and latches inspect
    /// if the touch is still down and stationary. A timer is required because
    /// DragGesture only reports *changes* — a perfectly still finger generates
    /// no events after touch-down.
    @State private var inspectHoldTask: Task<Void, Never>?
    @State private var touchDownTime: Date?

    /// Drives post-flick deceleration; cancelled by any new touch.
    @State private var momentumTask: Task<Void, Never>?

    /// Anchor date of the last haptic tick, so scrub jitter doesn't re-fire it.
    @State private var lastHapticAnchorDate: Date?

    /// While the user is (or recently was) navigating history, auto-return to
    /// "now" is paused until this instant. Refreshed by every scroll movement
    /// away from the live edge, cleared on return to it.
    @State private var autoFollowPausedUntil: Date?

    /// The jump to now button hides while the user pans, zooms or scrubs and
    /// fades back in a moment after, so it stays out of the way.
    @State private var showJumpToNow = true
    @State private var jumpToNowFadeTask: Task<Void, Never>?

    private var timeZoneForAxis: TimeZone {
        if Storage.shared.graphTimeZoneEnabled.value,
           let tz = TimeZone(identifier: Storage.shared.graphTimeZoneIdentifier.value)
        {
            return tz
        }
        return .current
    }

    var body: some View {
        VStack(spacing: 8) {
            zoomControls

            GeometryReader { geo in
                chart(viewport: geo.size)
            }
        }
        .background(Color(.systemBackground))
    }

    private var zoomControls: some View {
        HStack(spacing: 8) {
            zoomInButton

            HStack(spacing: 4) {
                zoomPresetButtons
            }
            .frame(maxWidth: .infinity)

            zoomOutButton
        }
        .frame(height: 32)
    }

    private var zoomPresetButtons: some View {
        ForEach(BGChartConfig.buttonZoomPresets, id: \.self) { seconds in
            zoomPresetButton(seconds: seconds)
        }
    }

    private var zoomInButton: some View {
        zoomStepButton(
            systemName: "plus.magnifyingglass",
            accessibilityLabel: "Zoom in",
            factor: 1 / BGChartConfig.buttonZoomFactor,
            disabled: interaction.visibleSeconds <= BGChartConfig.minVisibleSeconds
        )
    }

    private var zoomOutButton: some View {
        zoomStepButton(
            systemName: "minus.magnifyingglass",
            accessibilityLabel: "Zoom out",
            factor: BGChartConfig.buttonZoomFactor,
            disabled: interaction.visibleSeconds >= BGChartConfig.maxVisibleSeconds
        )
    }

    private func zoomStepButton(
        systemName: String,
        accessibilityLabel: String,
        factor: Double,
        disabled: Bool
    ) -> some View {
        Button {
            applyButtonZoom(interaction.visibleSeconds * factor, anchorToNow: false)
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 50, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(uiColor: .systemGray5))
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue("\(durationDescription(interaction.visibleSeconds)) visible")
    }

    private func zoomPresetButton(seconds: TimeInterval) -> some View {
        let selected = abs(interaction.visibleSeconds - seconds) < 1
        let title = "\(Int(seconds / 3600))h"

        return Button {
            applyButtonZoom(seconds, anchorToNow: true)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(selected ? Color.white : Color.accentColor)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(selected ? Color.accentColor : Color(uiColor: .systemGray5))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show \(durationDescription(seconds)) on chart")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func durationDescription(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int((seconds / 60).rounded())
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        let hourText = hours == 1 ? "1 hour" : "\(hours) hours"
        let minuteText = minutes == 1 ? "1 minute" : "\(minutes) minutes"

        if hours == 0 { return minuteText }
        if minutes == 0 { return hourText }
        return "\(hourText), \(minuteText)"
    }

    /// Changes the visible window through the native Swift Charts interaction
    /// state. Presets return to live data; incremental zoom keeps the current
    /// viewport centered, matching direct pinch behavior.
    private func applyButtonZoom(_ proposedSeconds: TimeInterval, anchorToNow: Bool) {
        let oldCenter = interaction.scrollPosition.addingTimeInterval(interaction.visibleSeconds / 2)
        let seconds = min(
            max(proposedSeconds, BGChartConfig.minVisibleSeconds),
            BGChartConfig.maxVisibleSeconds
        )

        momentumTask?.cancel()
        momentumTask = nil
        resetGestureState()
        tapped = nil

        interaction.visibleSeconds = seconds
        if anchorToNow {
            interaction.followLatest = true
            autoFollowPausedUntil = nil
            interaction.scrollPosition = clampedLeadingEdge(
                model.now.addingTimeInterval(-seconds * BGChartConfig.followNowFraction)
            )
        } else {
            interaction.scrollPosition = clampedLeadingEdge(
                oldCenter.addingTimeInterval(-seconds / 2)
            )
            updateFollowState()
        }
        updateRenderWindow(force: true)
        interaction.persistZoom()
    }

    private func chart(viewport: CGSize) -> some View {
        let viewportWidth = max(viewport.width, 1)
        let windowSeconds = max(renderWindowEnd.timeIntervalSince(renderWindowStart), 1)
        let canvasWidth = viewportWidth * CGFloat(windowSeconds / interaction.visibleSeconds)
        // Pixel offset of the canvas for the current leading-edge date.
        // Derived, not stored: re-anchoring the window recomputes it consistently.
        let canvasOffsetX = CGFloat(
            interaction.scrollPosition.timeIntervalSince(renderWindowStart) / windowSeconds
        ) * canvasWidth
        let scaleAnchor = pinchScaleAnchor(viewportWidth: viewportWidth, canvasWidth: canvasWidth)

        // Device status history panes stack under the main chart and share its
        // render window, offset and pinch transform.
        let panes = model.historyPanes
        let paneHeight = historyPaneHeight(viewportHeight: viewport.height, count: panes.count)
        let mainHeight = viewport.height - paneHeight * CGFloat(panes.count)

        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    BGChartCanvas(
                        model: model,
                        generation: model.generation,
                        isSmall: false,
                        windowStart: renderWindowStart,
                        windowEnd: renderWindowEnd,
                        canvasWidth: canvasWidth,
                        height: mainHeight,
                        visibleSeconds: interaction.visibleSeconds,
                        timeZone: timeZoneForAxis,
                        overrideMinSpan: overrideBandMinSpan,
                        meal: mealReminders.countdown, // Fork
                        mealDue: mealReminders.countdownDue // Fork
                    )
                    .equatable()
                    .offset(x: -canvasOffsetX)
                    .scaleEffect(x: pinchScale, y: 1, anchor: scaleAnchor)

                    // Pinned y-axis labels (BG trailing, basal leading) over the
                    // scrolling canvas. The canvas's own y-axis is hidden — its
                    // trailing edge sits far off-screen on the wide canvas.
                    StaticYAxisOverlay(generation: model.generation, maxBG: model.maxBG, maxBasal: model.maxBasal)
                        .equatable()
                        .frame(width: viewportWidth, height: mainHeight)
                        .allowsHitTesting(false)
                }
                .frame(width: viewportWidth, height: mainHeight, alignment: .topLeading)

                ForEach(panes) { pane in
                    ZStack(alignment: .topLeading) {
                        BGChartHistoryPaneCanvas(
                            pane: pane,
                            generation: model.generation,
                            now: model.now,
                            windowStart: renderWindowStart,
                            windowEnd: renderWindowEnd,
                            canvasWidth: canvasWidth,
                            height: paneHeight
                        )
                        .equatable()
                        .offset(x: -canvasOffsetX)
                        .scaleEffect(x: pinchScale, y: 1, anchor: scaleAnchor)

                        BGChartHistoryPaneAxisOverlay(pane: pane, generation: model.generation)
                            .equatable()
                            .frame(width: viewportWidth, height: paneHeight)
                            .allowsHitTesting(false)
                    }
                    .frame(width: viewportWidth, height: paneHeight, alignment: .topLeading)
                    .clipped()
                }
            }

            historyForecastOverlay(viewportWidth: viewportWidth)
                .allowsHitTesting(false)

            selectionOverlay(viewportWidth: viewportWidth, indicatorBottom: viewport.height)
                .allowsHitTesting(false)

            overrideBandLabelsOverlay(viewportWidth: viewportWidth)
                .allowsHitTesting(false)

            if !interaction.followLatest {
                jumpToNowButton
                    .frame(width: viewportWidth, height: mainHeight)
                    .opacity(showJumpToNow ? 1 : 0)
                    .allowsHitTesting(showJumpToNow)
            }
        }
        .frame(width: viewportWidth, height: viewport.height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(panAndInspectGesture(viewportWidth: viewportWidth))
        .simultaneousGesture(magnifyGesture(viewportWidth: viewportWidth))
        // Double-tap zooms in and triple-tap zooms out, one step of the
        // magnifying-glass buttons; a single tap selects a mark or follows a
        // pill's link. See registerTap.
        .simultaneousGesture(
            SpatialTapGesture()
                .onEnded { tap in
                    registerTap(at: tap.location, viewportWidth: viewportWidth, mainHeight: mainHeight)
                }
        )
        .onPreferenceChange(PlotFramePreferenceKey.self) { plotFrame = $0 }
        // The displays show the scrubbed time only while the finger is down.
        .onChange(of: isInspectLatched) { _, latched in
            if !latched { RetroSelection.shared.select(nil) }
        }
        .onChange(of: isInteracting) { _, interacting in
            updateJumpToNowVisibility(interacting: interacting)
        }
        .onPreferenceChange(PillSizePreferenceKey.self) { pillSize = $0 }
        .onChange(of: interaction.scrollPosition) { _, _ in
            updateRenderWindow()
            updateFollowState()
        }
        .onChange(of: interaction.visibleSeconds) { _, _ in
            updateRenderWindow(force: true)
        }
        .onChange(of: model.now) { _, _ in
            // New data while holding still: rebuild the scrubbed-time displays.
            if isInspectLatched, let selection {
                let anchor = selectionAnchor(for: selection)
                RetroSelection.shared.select(anchor.map { $0.readingDate ?? $0.date }, refresh: true)
            }
            if interaction.followLatest {
                scrollToNow(animated: true)
            } else if let pausedUntil = autoFollowPausedUntil, Date() >= pausedUntil {
                // Idle in history past the pause: the next data tick pulls the
                // chart back to live.
                scrollToNow(animated: true)
            }
            updateRenderWindow()
        }
        .onAppear {
            if !interaction.hasInitializedViewport {
                interaction.hasInitializedViewport = true
                scrollToNow(animated: false)
            } else if !interaction.followLatest {
                // Remounted while in history: re-arm the auto-return pause.
                autoFollowPausedUntil = Date().addingTimeInterval(BGChartConfig.autoFollowPause)
            }
            updateRenderWindow(force: true)
        }
        .onDisappear {
            momentumTask?.cancel()
            momentumTask = nil
            jumpToNowFadeTask?.cancel()
            resetGestureState()
        }
    }

    private var jumpToNowButton: some View {
        Button {
            scrollToNow(animated: true)
        } label: {
            Image(systemName: "arrow.right.to.line")
                .font(.footnote.bold())
                .foregroundColor(.primary)
                .padding(8)
                .background(Circle().fill(Color(.secondarySystemBackground)))
                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
        }
        .padding(.trailing, 44)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    /// A finger is on the chart (scrub, pan, pinch) or a flick is still gliding.
    private var isInteracting: Bool {
        isInspectLatched || panBaseline != nil || pinchAnchor != nil || momentumTask != nil
    }

    private func updateJumpToNowVisibility(interacting: Bool) {
        jumpToNowFadeTask?.cancel()
        if interacting {
            showJumpToNow = false
            return
        }
        jumpToNowFadeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.4)) {
                showJumpToNow = true
            }
        }
    }

    // MARK: Render window / follow state

    /// Re-anchors the render window when the visible window nears its edge.
    /// Between re-anchors, panning stays a pure offset transform.
    private func updateRenderWindow(force: Bool = false) {
        let visibleSeconds = interaction.visibleSeconds
        let pad = BGChartConfig.renderWindowPadFactor * visibleSeconds
        let margin = BGChartConfig.renderWindowMarginFactor * visibleSeconds
        let domainStart = model.domainStart
        let domainEnd = max(model.domainEnd, domainStart.addingTimeInterval(1))
        let visibleStart = max(interaction.scrollPosition, domainStart)
        // Before the first rebuild the scroll position can sit entirely outside
        // the (not yet populated) domain; never let the window invert.
        let visibleEnd = max(
            min(interaction.scrollPosition.addingTimeInterval(visibleSeconds), domainEnd),
            visibleStart
        )

        let nearLeft = visibleStart.timeIntervalSince(renderWindowStart) < margin
            && renderWindowStart > domainStart
        let nearRight = renderWindowEnd.timeIntervalSince(visibleEnd) < margin
            && renderWindowEnd < domainEnd
        let uncovered = visibleStart < renderWindowStart || visibleEnd > renderWindowEnd
        guard force || nearLeft || nearRight || uncovered else { return }

        let newStart = max(visibleStart.addingTimeInterval(-pad), domainStart)
        let newEnd = max(
            min(visibleEnd.addingTimeInterval(pad), domainEnd),
            newStart.addingTimeInterval(1)
        )
        guard newStart != renderWindowStart || newEnd != renderWindowEnd else { return }
        renderWindowStart = newStart
        renderWindowEnd = newEnd
    }

    /// Re-arms following only when the visible window's trailing edge has
    /// caught back up to "now"; otherwise the user is in history, and every
    /// movement there refreshes the auto-return pause.
    private func updateFollowState() {
        let trailingEdge = interaction.scrollPosition.addingTimeInterval(interaction.visibleSeconds)
        let follow = trailingEdge >= model.now.addingTimeInterval(-BGChartConfig.followEdgeTolerance)
        autoFollowPausedUntil = follow ? nil : Date().addingTimeInterval(BGChartConfig.autoFollowPause)
        if interaction.followLatest != follow {
            interaction.followLatest = follow
        }
    }

    /// Clamps a proposed leading edge so the visible window never leaves the domain.
    private func clampedLeadingEdge(_ proposed: Date) -> Date {
        // Before the first rebuild the domain is an epoch-0 placeholder;
        // clamping against it would pin the chart to "the beginning of time"
        // and (via the follow observer) disarm auto-following for good.
        guard model.domainEnd > model.domainStart.addingTimeInterval(1) else { return proposed }
        let earliest = model.domainStart
        let latest = model.domainEnd.addingTimeInterval(-interaction.visibleSeconds)
        return min(max(proposed, earliest), max(earliest, latest))
    }

    /// Positions "now" at `followNowFraction` of the visible window and keeps
    /// following armed. Never yanks the chart out from under an active gesture
    /// or momentum; the next data tick re-anchors as usual.
    private func scrollToNow(animated: Bool) {
        guard pinchAnchor == nil, panBaseline == nil, !isInspectLatched, momentumTask == nil else { return }
        interaction.followLatest = true
        let target = clampedLeadingEdge(
            model.now.addingTimeInterval(-interaction.visibleSeconds * BGChartConfig.followNowFraction)
        )
        // Animate only moves the render window already covers (its padding
        // guarantees a window around the visible edges): the offset transform
        // then interpolates over unchanged canvas content. A longer move
        // re-anchors the window, which would swap the content out from under
        // the in-flight animation — so deep returns snap instead.
        let distance = abs(target.timeIntervalSince(interaction.scrollPosition))
        if animated, distance <= interaction.visibleSeconds {
            withAnimation(.easeInOut(duration: 0.3)) {
                interaction.scrollPosition = target
            }
        } else {
            interaction.scrollPosition = target
        }
    }

    // MARK: Gestures

    private var isPinching: Bool { pinchAnchor != nil }

    /// Converts a horizontal translation (pt) into a time delta within the visible window.
    private func timeDelta(forTranslation dx: CGFloat, viewportWidth: CGFloat) -> TimeInterval {
        TimeInterval(dx / viewportWidth) * interaction.visibleSeconds
    }

    /// One-finger gesture: movement pans (with momentum on release); a press
    /// held in place latches into inspect, after which dragging scrubs the
    /// selection until the finger lifts. Panning only mutates scrollPosition
    /// (a transform) and scrubbing only the shell overlay, so neither path
    /// re-lays the canvas.
    private func panAndInspectGesture(viewportWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                momentumTask?.cancel()
                momentumTask = nil
                // A touch's first event has zero translation and precedes any
                // pinch, so gesture state still set here was leaked by a
                // system-cancelled touch (its onEnded never fired) and would
                // swallow this and every later touch.
                if value.translation == .zero, hasLeakedGestureState {
                    resetGestureState()
                }
                guard !isPinching else {
                    inspectHoldTask?.cancel()
                    if selection != nil { selection = nil }
                    panBaseline = nil
                    touchDownTime = nil
                    isInspectLatched = false
                    return
                }
                lastTouchLocation = value.location
                if touchDownTime == nil {
                    touchDownTime = value.time
                    scheduleInspectHold(viewportWidth: viewportWidth)
                }

                if isInspectLatched {
                    updateSelection(atViewportX: value.location.x, viewportWidth: viewportWidth)
                    return
                }

                let distance = hypot(value.translation.width, value.translation.height)
                if panBaseline == nil, distance < BGChartConfig.inspectMovementTolerance {
                    // Finger is stationary: the hold timer armed at touch-down
                    // will latch inspect if it stays that way.
                } else {
                    // Finger is travelling: pan. The touch can no longer become an inspect.
                    inspectHoldTask?.cancel()
                    if selection != nil { selection = nil }
                    if tapped != nil { tapped = nil }
                    if panBaseline == nil {
                        // Compensate for the distance already travelled inside the
                        // tolerance so the pan engages without a positional jump.
                        panBaseline = interaction.scrollPosition.addingTimeInterval(
                            timeDelta(forTranslation: value.translation.width, viewportWidth: viewportWidth)
                        )
                    }
                    if let baseline = panBaseline {
                        interaction.scrollPosition = clampedLeadingEdge(
                            baseline.addingTimeInterval(
                                -timeDelta(forTranslation: value.translation.width, viewportWidth: viewportWidth)
                            )
                        )
                    }
                }
            }
            .onEnded { value in
                inspectHoldTask?.cancel()
                if selection != nil { selection = nil }
                touchDownTime = nil
                isInspectLatched = false
                lastTouchLocation = nil
                lastHapticAnchorDate = nil
                let wasPanning = panBaseline != nil
                panBaseline = nil
                guard wasPanning, !isPinching else { return }
                // Momentum: initial velocity in seconds of chart time per second.
                let velocity = -timeDelta(forTranslation: value.velocity.width, viewportWidth: viewportWidth)
                startMomentum(velocitySecondsPerSecond: velocity)
            }
    }

    private var hasLeakedGestureState: Bool {
        pinchAnchor != nil || pinchScale != 1 || isInspectLatched
            || touchDownTime != nil || panBaseline != nil || selection != nil
    }

    private func resetGestureState() {
        RetroSelection.shared.select(nil)
        inspectHoldTask?.cancel()
        inspectHoldTask = nil
        pinchAnchor = nil
        pinchScale = 1
        isInspectLatched = false
        touchDownTime = nil
        panBaseline = nil
        selection = nil
        lastTouchLocation = nil
        lastHapticAnchorDate = nil
    }

    /// Arms the inspect hold: after `inspectHoldDelay`, if the touch is still
    /// down and has neither become a pan nor a pinch, latch into inspect mode
    /// at the finger's last known position — with a haptic so the mode change is felt.
    private func scheduleInspectHold(viewportWidth: CGFloat) {
        inspectHoldTask?.cancel()
        inspectHoldTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(BGChartConfig.inspectHoldDelay * 1_000_000_000))
            guard !Task.isCancelled,
                  touchDownTime != nil,
                  panBaseline == nil,
                  !isPinching,
                  !isInspectLatched
            else { return }

            isInspectLatched = true
            tapped = nil
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            scrubHaptic.prepare()
            if let location = lastTouchLocation {
                updateSelection(atViewportX: location.x, viewportWidth: viewportWidth)
            }
        }
    }

    private func updateSelection(atViewportX x: CGFloat, viewportWidth: CGFloat) {
        let fraction = min(max(x / viewportWidth, 0), 1)
        let date = interaction.scrollPosition.addingTimeInterval(
            interaction.visibleSeconds * TimeInterval(fraction)
        )
        selection = date
        let anchor = selectionAnchor(for: date)
        // A featherlight tick whenever the indicator snaps to a different slot.
        if let anchor, anchor.date != lastHapticAnchorDate {
            lastHapticAnchorDate = anchor.date
            scrubHaptic.selectionChanged()
            scrubHaptic.prepare()
        }
        RetroSelection.shared.select(anchor.map { $0.readingDate ?? $0.date })
    }

    /// Deceleration after a flick. Mutates only scrollPosition (a transform),
    /// so each frame costs a GPU translation — same profile as live panning.
    private func startMomentum(velocitySecondsPerSecond initialVelocity: TimeInterval) {
        let visibleSeconds = interaction.visibleSeconds
        // Ignore tiny flicks.
        guard abs(initialVelocity) > visibleSeconds * 0.05 else { return }
        momentumTask?.cancel()
        momentumTask = Task { @MainActor in
            var velocity = initialVelocity
            var expected = interaction.scrollPosition
            let frameDuration: TimeInterval = 1.0 / 60.0
            while !Task.isCancelled, abs(velocity) > visibleSeconds * 0.02 {
                try? await Task.sleep(nanoseconds: UInt64(frameDuration * 1_000_000_000))
                guard !Task.isCancelled else { break }
                // Someone else (small-chart tap, data snap) moved the chart: yield.
                guard interaction.scrollPosition == expected else { break }
                let next = clampedLeadingEdge(expected.addingTimeInterval(velocity * frameDuration))
                guard next != expected else { break } // hit a domain edge
                interaction.scrollPosition = next
                expected = next
                velocity *= 0.97
            }
            // Every reassignment of momentumTask cancels the old task first, so
            // an uncancelled task is still the current one and may clear the slot;
            // a cancelled one must not (it could clobber its successor).
            if !Task.isCancelled {
                momentumTask = nil
            }
        }
    }

    /// Two-finger pinch drives the zoom continuously, anchored under the pinch
    /// centroid. Zoom changes re-lay the canvas, so commits are quantized to a
    /// geometric grid to bound the number of re-layouts per pinch.
    private func magnifyGesture(viewportWidth _: CGFloat) -> some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                momentumTask?.cancel()
                momentumTask = nil
                if pinchAnchor == nil {
                    let fraction = min(max(value.startAnchor.x, 0), 1)
                    pinchAnchor = (
                        visibleAtStart: interaction.visibleSeconds,
                        anchorDate: interaction.scrollPosition.addingTimeInterval(
                            interaction.visibleSeconds * TimeInterval(fraction)
                        ),
                        anchorFraction: fraction
                    )
                    inspectHoldTask?.cancel()
                    if selection != nil { selection = nil }
                    if tapped != nil { tapped = nil }
                    isInspectLatched = false
                }
                guard let pinch = pinchAnchor, value.magnification > 0 else { return }

                // Live pinch previews as a transform: stretch the already-laid-out
                // canvas about the centroid. Pinch out (magnification > 1) narrows
                // the visible window, i.e. zooms in. Once the stretch drifts past
                // the commit threshold, a crisp re-layout is committed mid-gesture
                // and the transform continues from that new baseline.
                let proposed = min(
                    max(
                        pinch.visibleAtStart / TimeInterval(value.magnification),
                        BGChartConfig.minVisibleSeconds
                    ),
                    BGChartConfig.maxVisibleSeconds
                )
                pinchScale = CGFloat(interaction.visibleSeconds / proposed)

                let drift = BGChartConfig.pinchCommitScaleDrift
                if pinchScale > drift || pinchScale < 1 / drift {
                    commitPinchZoom(proposed)
                }
            }
            .onEnded { _ in
                guard pinchAnchor != nil else { return }
                commitPinchZoom(interaction.visibleSeconds / TimeInterval(pinchScale))
                // The commit no-ops when the zoom quantizes back to the current
                // value; the preview must still un-stretch.
                pinchScale = 1
                pinchAnchor = nil
                interaction.persistZoom()
            }
    }

    /// Quantizes to the geometric zoom grid and re-lays the canvas exactly
    /// once: window re-anchor happens in the same transaction.
    private func commitPinchZoom(_ proposed: TimeInterval) {
        guard let pinch = pinchAnchor else { return }
        let ratio = BGChartConfig.zoomStepRatio
        let base = BGChartConfig.zoomGridBaseSeconds
        let step = (log(proposed / base) / log(ratio)).rounded()
        var quantized = base * pow(ratio, step)
        quantized = min(
            max(quantized, BGChartConfig.minVisibleSeconds),
            BGChartConfig.maxVisibleSeconds
        )
        guard quantized != interaction.visibleSeconds else { return }

        interaction.visibleSeconds = quantized
        interaction.scrollPosition = clampedLeadingEdge(
            pinch.anchorDate.addingTimeInterval(-quantized * TimeInterval(pinch.anchorFraction))
        )
        updateRenderWindow(force: true)
        pinchScale = 1
    }

    /// Anchor for the live-pinch stretch: the centroid's layout position on
    /// the canvas, so the content under the fingers stays put on screen.
    private func pinchScaleAnchor(viewportWidth: CGFloat, canvasWidth: CGFloat) -> UnitPoint {
        guard let pinch = pinchAnchor, canvasWidth > 0 else { return .center }
        return UnitPoint(x: pinch.anchorFraction * viewportWidth / canvasWidth, y: 0.5)
    }

    /// Counts taps within the multi-tap window. A third tap zooms out at once;
    /// otherwise, once the window passes with no further tap, two taps zoom in
    /// and one selects what's under the first tap.
    private func registerTap(at location: CGPoint, viewportWidth: CGFloat, mainHeight: CGFloat) {
        tapResolveWork?.cancel()
        pendingTapCount += 1
        if pendingTapLocation == nil { pendingTapLocation = location }

        if pendingTapCount >= 3 {
            pendingTapCount = 0
            pendingTapLocation = nil
            tapZoom(by: BGChartConfig.buttonZoomFactor)
            return
        }

        let work = DispatchWorkItem {
            let count = pendingTapCount
            let first = pendingTapLocation
            pendingTapCount = 0
            pendingTapLocation = nil
            if count == 2 {
                tapZoom(by: 1 / BGChartConfig.buttonZoomFactor)
            } else if let first {
                handleTap(at: first, viewportWidth: viewportWidth, mainHeight: mainHeight)
            }
        }
        tapResolveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + BGChartConfig.multiTapWindow, execute: work)
    }

    /// Double- and triple-tap zoom: the same step as the magnifying-glass
    /// buttons, keeping the middle of the view in place.
    private func tapZoom(by factor: Double) {
        applyButtonZoom(interaction.visibleSeconds * factor, anchorToNow: false)
        // A tap zoom is over at once: hide the button and fade it back in.
        showJumpToNow = false
        updateJumpToNowVisibility(interacting: false)
    }

    // MARK: Selection

    private struct SelectionAnchor {
        /// Where the pill/indicator is drawn — a treatment's `drawnDate`, so the
        /// indicator lands on the symbol even when decluttering moved it.
        let date: Date
        let value: Double
        /// One pill entry per item under the selector (see PillLabel).
        let texts: [String]
        /// The BG reading under the selector, whose forecast can be shown.
        var readingDate: Date?
        /// The Treatments list entry a tap on the pill opens.
        var detail: Treatment?
        /// Fork: a reading was tapped: a tap on the pill opens the reading's page.
        var opensReading = false
        /// Fork: a band's pill fills with the band's color; any other linked pill is blue.
        var linkColor: Color?
        /// Fork: the reading's value, for its page, when the pill lists a reading.
        var readingMgdl: Double?
        /// Fork: a calibration was tapped: a tap on the pill opens its details.
        var calibrationID: String?
    }

    /// Feeds every treatment mark to `body`. Single source for both the scrub
    /// lookup and the tap hit test.
    private func forEachTreatmentAnchor(_ body: (BGChartModel.TreatmentPoint) -> Void) {
        for group in [model.boluses, model.carbs, model.smbs, model.bgChecks,
                      model.notes, model.sensorStates, model.suspends, model.resumes, model.sensorStarts]
        {
            for t in group {
                body(t)
            }
        }
    }

    /// Pill entry for a BG reading. Shared by the scrub lookup and the tap hit test.
    private func bgPillText(for point: BGChartModel.BGPoint) -> String {
        "BG\n\(Localizer.toDisplayUnits(String(Int(point.value))))\(RawBGChart.pillLine(at: point.date))\n\(model.pillTimeString(for: point.date))" // Fork: raw
    }

    private func bandPillTexts(at date: Date) -> [String] {
        var texts: [String] = []
        if let band = model.overrides
            .filter({ date >= $0.start && date <= $0.end })
            .max(by: { $0.start < $1.start })
        {
            texts.append(band.pillText)
        }
        if let band = model.tempTargets
            .filter({ date >= $0.start && date <= $0.end })
            .max(by: { $0.start < $1.start })
        {
            texts.append(band.pillText)
        }
        return texts
    }

    /// Band (override / temp target) under the given date+value, if any.
    private func bandAnchor(at date: Date, value: Double) -> SelectionAnchor? {
        for band in model.overrides where date >= band.start && date <= band.end {
            let bottom = overrideBandBottom(band, minSpan: overrideBandMinSpan)
            if value >= bottom, value <= band.yTop {
                let midY = (band.yTop + bottom) / 2
                return SelectionAnchor(date: date, value: midY, texts: [band.pillText], detail: band.detail,
                                       linkColor: model.overrideColor) // Fork
            }
        }
        for band in model.tempTargets where date >= band.start && date <= band.end {
            if value >= band.yBottom, value <= band.yTop {
                let midY = (band.yTop + band.yBottom) / 2
                return SelectionAnchor(date: date, value: midY, texts: [band.pillText], detail: band.detail,
                                       linkColor: model.tempTargetColor) // Fork
            }
        }
        return nil
    }

    /// Scrub lookup (time-only). The finger resolves to the grid mark whose
    /// block contains the scrub time (see BGChartScrubSlots); the indicator
    /// stands on the mark. The pill stacks every treatment in the block, then
    /// every BG reading in it, then any band at the mark, so it is constant
    /// across the block. The indicator's height comes from the reading nearest
    /// the mark, else the nearest treatment, else the band; an empty block
    /// shows nothing.
    private enum SelectionPurpose {
        /// Press-and-hold scrubbing: how things were at that time.
        case scrub
        /// A tap: what happened at that point.
        case tap
    }

    private func selectionAnchor(for selected: Date, purpose: SelectionPurpose = .scrub) -> SelectionAnchor? {
        let slot = model.scrubSlots.slot(containing: selected)
        let mark = slot.date

        var treatments: [BGChartModel.TreatmentPoint] = []
        forEachTreatmentAnchor { t in
            if slot.contains(t.date) { treatments.append(t) }
        }
        treatments.sort { $0.date < $1.date }
        let readings = model.bg.filter { slot.contains($0.date) }
        let bandTexts = bandPillTexts(at: mark)

        // Scrubbing shows no pill: the BG display and info table show the
        // values at the scrubbed time. A tap lists what happened there.
        // Fork: an override or temp target shows only when its band is tapped.
        let texts = purpose == .tap ? treatments.map(\.pillText) + readings.map(bgPillText) : []
        if purpose == .tap, texts.isEmpty { return nil } // Fork

        func distanceToMark(_ date: Date) -> TimeInterval { abs(date.timeIntervalSince(mark)) }

        var value: Double?
        let nearestReading = readings.min(by: { distanceToMark($0.date) < distanceToMark($1.date) })
        if let reading = nearestReading {
            value = reading.value
        } else if let nearest = treatments.min(by: { distanceToMark($0.date) < distanceToMark($1.date) }) {
            value = nearest.sgv
        } else if !bandTexts.isEmpty {
            if let band = model.overrides.first(where: { mark >= $0.start && mark <= $0.end })
                ?? model.tempTargets.first(where: { mark >= $0.start && mark <= $0.end })
            {
                value = (band.yTop + band.yBottom) / 2
            }
        }

        guard let value else { return nil }
        return SelectionAnchor(date: mark, value: value, texts: texts, readingDate: nearestReading?.date)
    }

    /// Tap hit test (screen-space, 2D). Treatments take priority, then BG
    /// points, then the override/temp-target bands under the finger.
    /// Returns nil when the tap lands on nothing — which clears the pill.
    private func tappedAnchor(at location: CGPoint, viewportWidth: CGFloat) -> SelectionAnchor? {
        let radius = BGChartConfig.tapHitRadius
        var best: SelectionAnchor?
        var bestDistance2 = radius * radius

        func consider(_ date: Date, _ value: Double, _ text: String, isReading: Bool = false, detail: Treatment? = nil) {
            let dx = xPosition(for: date, viewportWidth: viewportWidth) - location.x
            let dy = yPosition(forValue: value) - location.y
            let d2 = dx * dx + dy * dy
            if d2 <= bestDistance2 {
                bestDistance2 = d2
                best = SelectionAnchor(date: date, value: value, texts: [text], readingDate: isReading ? date : nil, detail: detail,
                                       opensReading: isReading, readingMgdl: isReading ? value : nil) // Fork
            }
        }

        // Fork: a tap anywhere on an override's or temp target's band opens it; a tap on anything
        // else shows that alone, without the band it falls in.
        let date = interaction.scrollPosition.addingTimeInterval(
            interaction.visibleSeconds * TimeInterval(location.x / viewportWidth)
        )
        if let band = bandAnchor(at: date, value: value(atY: location.y)) { return band }
        forEachTreatmentAnchor { consider($0.drawnDate, $0.sgv, $0.pillText, detail: $0.detail) }
        for mark in model.calibrationMarks { // Fork: a calibration's pill opens its details
            let dx = xPosition(for: mark.date, viewportWidth: viewportWidth) - location.x
            let dy = yPosition(forValue: mark.mgdl) - location.y
            if dx * dx + dy * dy <= bestDistance2 {
                bestDistance2 = dx * dx + dy * dy
                best = SelectionAnchor(date: mark.date, value: mark.mgdl, texts: [mark.pillText], calibrationID: mark.id)
            }
        }
        // Fork: the nearest treatment and the nearest reading. Where they are drawn on top of each
        // other, as a fingerstick on the CGM line, the pill lists both, the reading below, so either
        // can be opened; otherwise the one nearer the finger shows.
        let treatment = best
        let treatmentDistance2 = bestDistance2
        best = nil
        bestDistance2 = radius * radius
        for p in model.bg {
            consider(p.date, p.value, bgPillText(for: p), isReading: true)
        }
        guard let treatment else { return best }
        guard let reading = best else { return treatment }
        let dx = xPosition(for: treatment.date, viewportWidth: viewportWidth) - xPosition(for: reading.date, viewportWidth: viewportWidth)
        let dy = yPosition(forValue: treatment.value) - yPosition(forValue: reading.value)
        guard dx * dx + dy * dy <= Self.overlapDistance * Self.overlapDistance else {
            return treatmentDistance2 <= bestDistance2 ? treatment : reading
        }
        return SelectionAnchor(date: treatment.date, value: treatment.value, texts: treatment.texts + reading.texts,
                               readingDate: reading.readingDate, detail: treatment.detail, opensReading: true,
                               readingMgdl: reading.readingMgdl, calibrationID: treatment.calibrationID)
    }

    /// Fork: marks closer than this on screen are drawn on top of each other.
    private static let overlapDistance: CGFloat = 12

    /// A tap on a linked pill opens its treatment. Otherwise taps on the main
    /// chart hit-test its marks, and taps on a history pane select by time
    /// alone, like a scrub.
    private func handleTap(at location: CGPoint, viewportWidth: CGFloat, mainHeight: CGFloat) {
        guard plotFrame.height > 0 else { return }
        // Fork: a tapped reading's pill opens the reading. A pill that lists a treatment above the
        // reading opens the treatment from its upper row.
        if let anchor = tapped, anchor.opensReading, let readingDate = anchor.readingDate,
           let frame = pillFrame(for: anchor, viewportWidth: viewportWidth),
           frame.insetBy(dx: -BGChartConfig.pillLinkSlop, dy: -BGChartConfig.pillLinkSlop).contains(location),
           (anchor.detail == nil && anchor.calibrationID == nil) || anchor.texts.count < 2 || location.y >= frame.midY
        {
            momentumTask?.cancel()
            momentumTask = nil
            resetGestureState()
            tapped = nil
            BGReadingDetailPresenter.shared.open(BGReadingSelection(date: readingDate, mgdl: anchor.readingMgdl ?? anchor.value))
            return
        }
        if let calibrationID = tapped?.calibrationID, // Fork: a calibration's pill opens its details
           let frame = pillFrame(for: tapped, viewportWidth: viewportWidth),
           frame.insetBy(dx: -BGChartConfig.pillLinkSlop, dy: -BGChartConfig.pillLinkSlop).contains(location)
        {
            momentumTask?.cancel()
            momentumTask = nil
            resetGestureState()
            tapped = nil
            CGMCalibrationDetailPresenter.shared.open(calibrationID)
            return
        }
        if let detail = tapped?.detail,
           let frame = pillFrame(for: tapped, viewportWidth: viewportWidth),
           frame.insetBy(dx: -BGChartConfig.pillLinkSlop, dy: -BGChartConfig.pillLinkSlop).contains(location)
        {
            momentumTask?.cancel()
            momentumTask = nil
            resetGestureState()
            tapped = nil
            selectedTreatment = detail
            return
        }
        if location.y > mainHeight {
            let date = interaction.scrollPosition.addingTimeInterval(
                interaction.visibleSeconds * TimeInterval(location.x / viewportWidth)
            )
            tapped = selectionAnchor(for: date, purpose: .tap)
        } else {
            tapped = tappedAnchor(at: location, viewportWidth: viewportWidth)
        }
    }

    /// Pane height for `count` history panes, leaving the main chart most of the space.
    private func historyPaneHeight(viewportHeight: CGFloat, count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let preferred = min(max(viewportHeight * 0.15, 44), 72)
        return min(preferred, viewportHeight * 0.45 / CGFloat(count))
    }

    /// The anchor the overlay should show: a live scrub wins over a sticky tap.
    private func activeAnchor() -> SelectionAnchor? {
        if isInspectLatched, let selected = selection {
            return selectionAnchor(for: selected)
        }
        return tapped
    }

    // MARK: Value-to-pixel maps (shared by the selection overlay and tap hit test)

    private func xPosition(for date: Date, viewportWidth: CGFloat) -> CGFloat {
        CGFloat(
            date.timeIntervalSince(interaction.scrollPosition) / interaction.visibleSeconds
        ) * viewportWidth
    }

    /// `overrideBandMinHeight` (the band's fixed on-screen height) in mg/dL at the current scale.
    private var overrideBandMinSpan: Double {
        guard plotFrame.height > 0 else { return 0 }
        return Double(overrideBandMinHeight) * chartYDomainUpperBound(model.maxBG) / Double(plotFrame.height)
    }

    private func yPosition(forValue value: Double) -> CGFloat {
        let yMax = chartYDomainUpperBound(model.maxBG)
        let clamped = min(max(value, 0), yMax)
        return plotFrame.minY + CGFloat(1 - clamped / yMax) * plotFrame.height
    }

    private func value(atY y: CGFloat) -> Double {
        guard plotFrame.height > 0 else { return 0 }
        let yMax = chartYDomainUpperBound(model.maxBG)
        let fraction = 1 - (y - plotFrame.minY) / plotFrame.height
        return Double(min(max(fraction, 0), 1)) * yMax
    }

    @ViewBuilder
    private func overrideBandLabelsOverlay(viewportWidth: CGFloat) -> some View {
        if plotFrame.height > 0 {
            let visibleStart = interaction.scrollPosition
            let visibleEnd = interaction.scrollPosition.addingTimeInterval(interaction.visibleSeconds)

            ForEach(model.overrides.filter { $0.end >= visibleStart && $0.start <= visibleEnd }) { band in
                let visibleBandStart = max(band.start, visibleStart)
                let visibleBandEnd = min(band.end, visibleEnd)
                let xStart = xPosition(for: visibleBandStart, viewportWidth: viewportWidth)
                let xEnd = xPosition(for: visibleBandEnd, viewportWidth: viewportWidth)
                let bandWidth = max(0, xEnd - xStart)
                let y = yPosition(forValue: (overrideBandBottom(band, minSpan: overrideBandMinSpan) + band.yTop) / 2)

                if bandWidth > 24 {
                    Text(band.label)
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.trailing, 10)
                        .frame(width: max(0, bandWidth - 6), alignment: .trailing)
                        .clipped()
                        .position(x: xStart + bandWidth / 2, y: y)
                }
            }
        }
    }

    /// Screen frame of the pill for `anchor`, or nil when no pill is drawn.
    /// Shared by the overlay and the tap that follows a pill's link.
    private func pillFrame(for anchor: SelectionAnchor?, viewportWidth: CGFloat) -> CGRect? {
        guard plotFrame.height > 0, let anchor, !anchor.texts.isEmpty else { return nil }
        let x = xPosition(for: anchor.date, viewportWidth: viewportWidth)
        guard x >= 0, x <= viewportWidth else { return nil }
        let pillW = max(min(scaledPillWidth, min(300, viewportWidth - 16)), 1)
        let pillH = max(min(scaledPillHeight, plotFrame.height - 8), 1)
        let center = pillPosition(pillW: pillW, pillH: pillH, viewportWidth: viewportWidth)
        return CGRect(x: center.x - pillW / 2, y: center.y - pillH / 2, width: pillW, height: pillH)
    }

    /// The pill sits in a fixed spot: centered across the plot, just below
    /// the override banner lane, clamped inside the plot.
    private func pillPosition(pillW: CGFloat, pillH: CGFloat, viewportWidth: CGFloat) -> CGPoint {
        let x = min(max(plotFrame.midX, pillW / 2 + 4), viewportWidth - pillW / 2 - 4)
        let preferredY = yPosition(forValue: model.maxBG - 25) + 8 + pillH / 2
        let y = min(max(preferredY, plotFrame.minY + pillH / 2 + 4), plotFrame.maxY - pillH / 2 - 4)
        return CGPoint(x: x, y: y)
    }

    /// The forecast the loop made from the scrubbed BG reading, drawn in the
    /// shell like the pill so scrubbing never re-lays the canvas.
    @ViewBuilder
    private func historyForecastOverlay(viewportWidth: CGFloat) -> some View {
        if isInspectLatched, plotFrame.height > 0,
           let readingDate = activeAnchor()?.readingDate,
           let forecast = BGChartHistory.forecast(forReadingAt: readingDate)
        {
            ZStack(alignment: .topLeading) {
                if !forecast.cone.isEmpty {
                    Path { path in
                        for (index, pt) in forecast.cone.enumerated() {
                            let point = CGPoint(x: xPosition(for: pt.date, viewportWidth: viewportWidth), y: yPosition(forValue: pt.yMax))
                            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                        for pt in forecast.cone.reversed() {
                            path.addLine(to: CGPoint(x: xPosition(for: pt.date, viewportWidth: viewportWidth), y: yPosition(forValue: pt.yMin)))
                        }
                        path.closeSubpath()
                    }
                    .fill(Color(.systemBlue).opacity(0.3))
                }
                ForEach(forecast.curves) { curve in
                    Path { path in
                        for (index, pt) in curve.points.enumerated() {
                            let point = CGPoint(x: xPosition(for: pt.date, viewportWidth: viewportWidth), y: yPosition(forValue: pt.value))
                            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                    }
                    .stroke(curve.color, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                }
            }
        }
    }

    /// Vertical indicator + pill for the current selection, rendered in the
    /// shell with the same linear maps the canvas uses — neither scrubbing
    /// nor a tapped pill ever re-lays the canvas.
    ///
    /// The pill wraps long texts (notes) at its max width; placement uses the
    /// measured pill size so the pill always sits fully on screen, below the
    /// anchor when there is room and above it otherwise. Wrapping relies on
    /// SwiftUI's word wrapping, which respects the actual font metrics, so
    /// there is no manual line splitting.
    @ViewBuilder
    private func selectionOverlay(viewportWidth: CGFloat, indicatorBottom: CGFloat) -> some View {
        if plotFrame.height > 0, let anchor = activeAnchor() {
            let x = xPosition(for: anchor.date, viewportWidth: viewportWidth)
            if x >= 0, x <= viewportWidth {
                // With history panes the indicator runs down through them too.
                let lineBottom = model.historyPanes.isEmpty ? plotFrame.maxY : indicatorBottom

                Rectangle()
                    .fill(Color.primary.opacity(0.5))
                    .frame(width: 1, height: lineBottom - plotFrame.minY)
                    .position(x: x, y: (plotFrame.minY + lineBottom) / 2)

                if let frame = pillFrame(for: anchor, viewportWidth: viewportWidth) {
                    PillLabel(
                        texts: anchor.texts,
                        maxWidth: min(300, viewportWidth - 16),
                        showsLink: anchor.detail != nil || anchor.opensReading || anchor.calibrationID != nil, // Fork: a reading or calibration opens too
                        size: frame.size,
                        linkColor: anchor.linkColor ?? .blue, // Fork: the band's color for a band only
                        sender: anchor.texts.count == 1 ? anchor.detail?.remoteSource?.sender : nil
                    )
                    .position(x: frame.midX, y: frame.midY)
                }
            }
        }
    }
}

// MARK: - Small chart (overview + tap/drag-to-navigate)

private struct SmallBGChart: View {
    @ObservedObject var model: BGChartModel
    @ObservedObject var interaction: BGChartInteraction

    /// True once the touch has travelled far enough to count as a drag; from
    /// then on the main chart tracks the finger live instead of waiting for release.
    @State private var isScrubbing = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let domainSeconds = max(model.domainEnd.timeIntervalSince(model.domainStart), 1)

            ZStack(alignment: .topLeading) {
                BGChartCanvas(
                    model: model,
                    generation: model.generation,
                    isSmall: true,
                    windowStart: model.domainStart,
                    windowEnd: model.domainStart.addingTimeInterval(domainSeconds),
                    canvasWidth: width,
                    height: geo.size.height,
                    visibleSeconds: domainSeconds,
                    timeZone: .current
                )
                .equatable()

                viewportBox(width: width, height: geo.size.height, domainSeconds: domainSeconds)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        // Zero translation = fresh touch; clear a scrub flag
                        // leaked by a system-cancelled touch.
                        if value.translation == .zero {
                            isScrubbing = false
                        }
                        let distance = hypot(value.translation.width, value.translation.height)
                        if isScrubbing || distance >= BGChartConfig.inspectMovementTolerance {
                            isScrubbing = true
                            navigate(toLocalX: value.location.x, width: width, domainSeconds: domainSeconds, animated: false)
                        }
                    }
                    .onEnded { value in
                        navigate(toLocalX: value.location.x, width: width, domainSeconds: domainSeconds, animated: !isScrubbing)
                        isScrubbing = false
                    }
            )
        }
        .background(Color(.systemBackground))
    }

    /// Box showing where the main chart's visible window currently sits.
    private func viewportBox(width: CGFloat, height: CGFloat, domainSeconds: TimeInterval) -> some View {
        let startFraction = interaction.scrollPosition.timeIntervalSince(model.domainStart) / domainSeconds
        let boxWidth = min(max(2, CGFloat(interaction.visibleSeconds / domainSeconds) * width), width)
        let boxLeft = min(max(CGFloat(startFraction) * width, 0), width - boxWidth)
        return Rectangle()
            .fill(Color.primary.opacity(0.08))
            .overlay(Rectangle().stroke(Color.primary.opacity(0.35), lineWidth: 1))
            .frame(width: boxWidth, height: height)
            .offset(x: boxLeft)
    }

    /// Maps a touch x to a time and recenters the main chart on it (clamped to
    /// the data window). Following re-arms automatically via the main chart's
    /// scroll observer if the user lands back at the latest data.
    private func navigate(toLocalX x: CGFloat, width: CGFloat, domainSeconds: TimeInterval, animated: Bool) {
        let fraction = min(max(x / width, 0), 1)
        let date = model.domainStart.addingTimeInterval(domainSeconds * TimeInterval(fraction))
        let length = interaction.visibleSeconds
        var target = date.addingTimeInterval(-length / 2)
        let minStart = model.domainStart
        let maxStart = model.domainEnd.addingTimeInterval(-length)
        if maxStart > minStart {
            target = min(max(target, minStart), maxStart)
        }
        // Same rule as the main chart's scrollToNow: only nearby targets (still
        // inside the render window) animate cleanly; long jumps snap. Live
        // drag-tracking never animates — each move must land within the frame.
        if animated, abs(target.timeIntervalSince(interaction.scrollPosition)) <= interaction.visibleSeconds {
            withAnimation(.easeInOut(duration: 0.3)) {
                interaction.scrollPosition = target
            }
        } else {
            interaction.scrollPosition = target
        }
    }
}

// MARK: - Canvas (laid out once per data / zoom change; translated while panning)

/// The chart content, laid out over the render window at fixed width. Stored
/// properties deliberately exclude the pan position, and the explicit
/// Equatable conformance below compares only cheap metadata (`generation`
/// stands in for the data arrays) — so SwiftUI provably skips this body
/// during panning and momentum.
private struct BGChartCanvas: View, Equatable {
    let model: BGChartModel // plain reference on purpose: updates arrive via `generation`
    let generation: Int
    let isSmall: Bool
    let windowStart: Date
    let windowEnd: Date
    let canvasWidth: CGFloat
    let height: CGFloat
    let visibleSeconds: TimeInterval
    let timeZone: TimeZone
    /// Override band height in mg/dL (main chart only; 0 keeps the band's own height).
    var overrideMinSpan: Double = 0
    var meal: MealCountdown? // Fork: the meal reminder counting down (main chart only)
    var mealDue = false // Fork

    static func == (lhs: BGChartCanvas, rhs: BGChartCanvas) -> Bool {
        lhs.generation == rhs.generation &&
            lhs.isSmall == rhs.isSmall &&
            lhs.windowStart == rhs.windowStart &&
            lhs.windowEnd == rhs.windowEnd &&
            lhs.canvasWidth == rhs.canvasWidth &&
            lhs.height == rhs.height &&
            lhs.visibleSeconds == rhs.visibleSeconds &&
            lhs.timeZone == rhs.timeZone &&
            lhs.overrideMinSpan == rhs.overrideMinSpan &&
            lhs.meal == rhs.meal && lhs.mealDue == rhs.mealDue // Fork
    }

    private var basalScale: Double {
        guard model.maxBasal > 0 else { return 0 }
        return model.maxBG / model.maxBasal
    }

    var body: some View {
        let showTreatments = !isSmall || model.smallGraphTreatments
        let chart = Chart {
            if showTreatments {
                bgBandMarks
                basalMarks
                scheduledBasalMarks
            }
            coneMarks
            if !isSmall {
                yesterdayMarks
                RawBGChart.marks(windowedLine(SmoothedGlucose.chartPoints) { $0.date }) // Fork: Trio's raw readings, behind them
                // Under the readings, so low BG stays visible above the band.
                historyOverlayMarks
            }
            bgLineMarks
            bgPointsMark
            if !isSmall {
                smoothedBGMarks
            }
            predictionLineMark
            predictionVariantMarks
            if showTreatments {
                treatmentMarks
            }
            if model.showPriorDayTime {
                priorDayTimeRuleMarks
            }
            if !isSmall {
                ruleMarks
            } else if model.showMidnight {
                midnightRuleMarks
            }
            mealReminderMarks(meal, due: mealDue, now: model.now, top: chartYDomainUpperBound(model.maxBG)) // Fork
            cgmCalibrationMarks(windowed(model.calibrationMarks) { $0.date }, small: isSmall) // Fork
        }
        .chartXScale(domain: windowStart ... windowEnd)
        .chartYScale(domain: 0 ... chartYDomainUpperBound(model.maxBG))
        // Predictions don't raise the scale, so clip lines that run above it.
        .chartPlotStyle { $0.clipped() }
        .chartLegend(.hidden)
        .chartYAxis(.hidden)

        return Group {
            if isSmall {
                chart.chartXAxis(.hidden)
            } else {
                chart.chartXAxis {
                    AxisMarks(values: xAxisMarkDates()) { value in
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                xAxisLabel(for: date)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: canvasWidth, height: height)
    }

    // MARK: Windowing

    // The mark series sliced to the render window: marks outside it clip
    // invisibly but still cost layout, so an unfiltered re-layout does several
    // times the work for nothing.

    private func windowed<T>(_ items: [T], date: (T) -> Date) -> [T] {
        items.filter { item in
            let d = date(item)
            return d >= windowStart && d <= windowEnd
        }
    }

    private func windowedLine<T>(_ items: [T], date: (T) -> Date) -> [T] {
        chartWindowedLine(items, windowStart: windowStart, windowEnd: windowEnd, date: date)
    }

    // MARK: X axis

    /// Grid/label stride ladder for the current zoom level.
    private var xAxisStrideSeconds: TimeInterval {
        let visibleHours = visibleSeconds / 3600
        if visibleHours <= 2 { return 1800 }
        if visibleHours <= 6 { return 3600 }
        if visibleHours <= 12 { return 2 * 3600 }
        return 4 * 3600
    }

    /// Axis mark dates anchored to local midnight (in the configured graph
    /// time zone), unlike `.stride(by: .hour)`, which anchors to the domain start.
    private func xAxisMarkDates() -> [Date] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let stride = xAxisStrideSeconds
        var mark = cal.startOfDay(for: windowStart)
        var marks: [Date] = []
        while mark <= windowEnd {
            if mark >= windowStart {
                marks.append(mark)
            }
            mark = mark.addingTimeInterval(stride)
        }
        return marks
    }

    /// Midnight ticks carry the day ("Tue 7") so panned-back history stays
    /// unambiguous; other ticks show the hour (plus minutes at sub-hour strides).
    private func xAxisLabel(for date: Date) -> some View {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute], from: date)
        return Group {
            if comps.hour == 0, comps.minute == 0 {
                Text(date, format: .dateTime.weekday(.abbreviated).day())
            } else if xAxisStrideSeconds < 3600 {
                Text(date, format: .dateTime.hour().minute())
            } else {
                Text(date, format: .dateTime.hour())
            }
        }
        .font(.footnote)
        .environment(\.timeZone, timeZone)
    }

    // MARK: Marks

    @ChartContentBuilder
    private var bgBandMarks: some ChartContent {
        ForEach(model.overrides.filter { $0.end >= windowStart && $0.start <= windowEnd }) { band in
            RectangleMark(
                xStart: .value("start", band.start),
                xEnd: .value("end", band.end),
                yStart: .value("yBottom", overrideBandBottom(band, minSpan: overrideMinSpan)),
                yEnd: .value("yTop", band.yTop)
            )
            .foregroundStyle(model.overrideColor.opacity(0.6))
        }

        ForEach(model.tempTargets.filter { $0.end >= windowStart && $0.start <= windowEnd }) { band in
            RectangleMark(
                xStart: .value("start", band.start),
                xEnd: .value("end", band.end),
                yStart: .value("yBottom", band.yBottom),
                yEnd: .value("yTop", band.yTop)
            )
            .foregroundStyle(model.tempTargetColor.opacity(0.5))
        }
    }

    @ChartContentBuilder
    private var basalMarks: some ChartContent {
        ForEach(model.basal.filter { $0.end >= windowStart && $0.start <= windowEnd }) { step in
            RectangleMark(
                xStart: .value("start", step.start),
                xEnd: .value("end", step.end),
                yStart: .value("yBottom", 0.0),
                yEnd: .value("rate", step.rate * basalScale)
            )
            .foregroundStyle(.blue.opacity(0.35))
        }
    }

    @ChartContentBuilder
    private var scheduledBasalMarks: some ChartContent {
        ForEach(windowedLine(model.basalScheduled) { $0.date }) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("rate", pt.rate * basalScale),
                series: .value("series", "basalScheduled")
            )
            .lineStyle(StrokeStyle(lineWidth: 2, dash: [10, 5]))
            .foregroundStyle(Color.blue.opacity(0.8))
        }
    }

    @ChartContentBuilder
    private var coneMarks: some ChartContent {
        ForEach(windowedLine(model.cone) { $0.date }) { pt in
            AreaMark(
                x: .value("time", pt.date),
                yStart: .value("yMin", pt.yMin),
                yEnd: .value("yMax", pt.yMax)
            )
            // Same fill as Trio's cone.
            .foregroundStyle(Color(.systemBlue).opacity(0.4))
            .interpolationMethod(.monotone)
        }
    }

    @ChartContentBuilder
    private var yesterdayMarks: some ChartContent {
        ForEach(windowedLine(model.yesterday) { $0.date }) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("bg", pt.value),
                series: .value("series", "yesterday")
            )
            .foregroundStyle(Color(.systemGray).opacity(0.4))
            .lineStyle(StrokeStyle(lineWidth: 1.5))
            .interpolationMethod(.linear)
        }
    }

    @ChartContentBuilder
    private var bgLineMarks: some ChartContent {
        if model.showLines {
            ForEach(model.bgRuns) { run in
                if let first = run.points.first, let last = run.points.last,
                   last.date >= windowStart, first.date <= windowEnd
                {
                    ForEach(windowedLine(run.points) { $0.date }) { pt in
                        LineMark(
                            x: .value("time", pt.date),
                            y: .value("bg", pt.value),
                            series: .value("series", "bg-\(run.id)")
                        )
                        .foregroundStyle(run.color)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        .interpolationMethod(.linear)
                    }
                }
            }
        }
    }

    @ChartContentBuilder
    private var bgPointsMark: some ChartContent {
        if model.showDots {
            ForEach(windowed(model.bg) { $0.date }) { pt in
                PointMark(
                    x: .value("time", pt.date),
                    y: .value("bg", pt.value)
                )
                .symbolSize(isSmall ? 14 : 30)
                .foregroundStyle(pt.color)
            }
        }
    }

    @ChartContentBuilder
    private var historyOverlayMarks: some ChartContent {
        if let overlay = model.historyOverlay {
            // Shade under IOB and COB so the curves read clearly over the BG chart.
            ForEach(overlay.series.filter(\.kind.fillsArea)) { series in
                ForEach(windowedLine(series.points) { $0.date }) { pt in
                    AreaMark(
                        x: .value("time", pt.date),
                        yStart: .value("baseline", 0),
                        yEnd: .value(series.kind.title, pt.value),
                        series: .value("series", "overlay-area-\(series.id)-\(pt.segment)")
                    )
                    .foregroundStyle(series.color.opacity(series.kind == .iob ? 0.14 : 0.2))
                    .interpolationMethod(.linear)
                }
            }
            ForEach(overlay.series) { series in
                ForEach(windowedLine(series.points) { $0.date }) { pt in
                    LineMark(
                        x: .value("time", pt.date),
                        y: .value(series.kind.title, pt.value),
                        series: .value("series", "overlay-\(series.id)-\(pt.segment)")
                    )
                    .foregroundStyle(series.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: series.isForecast ? [4, 3] : []))
                }
            }
        }
    }

    @ChartContentBuilder
    private var smoothedBGMarks: some ChartContent {
        ForEach(windowedLine(model.smoothedBG) { $0.date }) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("bg", pt.value),
                series: .value("series", "smoothed-\(pt.segment)")
            )
            .foregroundStyle(Color.cyan)
            .lineStyle(StrokeStyle(lineWidth: 2))
            .interpolationMethod(.linear)
        }
    }

    @ChartContentBuilder
    private var predictionLineMark: some ChartContent {
        ForEach(windowedLine(model.prediction) { $0.date }) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("bg", pt.value),
                series: .value("series", "prediction")
            )
            .foregroundStyle(.purple)
            .lineStyle(StrokeStyle(lineWidth: 2))
        }
    }

    @ChartContentBuilder
    private var predictionVariantMarks: some ChartContent {
        ForEach(windowedLine(model.ztPrediction) { $0.date }) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("bg", pt.value),
                series: .value("series", "zt")
            )
            .foregroundStyle(Color("ZT"))
            .lineStyle(StrokeStyle(lineWidth: 2))
        }

        ForEach(windowedLine(model.iobPrediction) { $0.date }) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("bg", pt.value),
                series: .value("series", "iob")
            )
            .foregroundStyle(Color("Insulin"))
            .lineStyle(StrokeStyle(lineWidth: 2))
        }

        ForEach(windowedLine(model.cobPrediction) { $0.date }) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("bg", pt.value),
                series: .value("series", "cob")
            )
            .foregroundStyle(Color(.systemOrange))
            .lineStyle(StrokeStyle(lineWidth: 2))
        }

        ForEach(windowedLine(model.uamPrediction) { $0.date }) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("bg", pt.value),
                series: .value("series", "uam")
            )
            .foregroundStyle(Color("UAM"))
            .lineStyle(StrokeStyle(lineWidth: 2))
        }
    }

    @ChartContentBuilder
    private var treatmentMarks: some ChartContent {
        ForEach(windowed(model.boluses) { $0.drawnDate }) { pt in
            PointMark(
                x: .value("time", pt.drawnDate),
                y: .value("sgv", pt.sgv)
            )
            .symbolSize(isSmall ? 24 : 64)
            .foregroundStyle(Color.blue.opacity(0.75))
            .annotation(position: .top, alignment: .center) {
                if !isSmall, Storage.shared.showValues.value {
                    Text(pt.label).font(.caption2).foregroundColor(.primary)
                }
            }
        }

        ForEach(windowed(model.carbs) { $0.drawnDate }) { pt in
            PointMark(
                x: .value("time", pt.drawnDate),
                y: .value("sgv", pt.sgv)
            )
            .symbolSize(isSmall ? 24 : 64)
            .foregroundStyle(Color.orange.opacity(0.75))
            .annotation(position: .top, alignment: .center) {
                if !isSmall, Storage.shared.showValues.value {
                    Text(pt.label).font(.caption2).foregroundColor(.primary)
                }
            }
        }

        ForEach(windowed(model.smbs) { $0.drawnDate }) { pt in
            PointMark(
                x: .value("time", pt.drawnDate),
                y: .value("sgv", pt.sgv)
            )
            .symbol(DownwardTriangle())
            .symbolSize(isSmall ? 28 : 64)
            .foregroundStyle(Color.blue.opacity(0.75))
            .annotation(position: .top, alignment: .center) {
                if !isSmall, Storage.shared.showValues.value {
                    Text(pt.label).font(.caption2).foregroundColor(.primary)
                }
            }
        }

        ForEach(windowed(model.bgChecks) { $0.drawnDate }) { pt in
            PointMark(
                x: .value("time", pt.drawnDate),
                y: .value("sgv", pt.sgv)
            )
            .symbolSize(isSmall ? 22 : 54)
            .foregroundStyle(Color.red.opacity(0.75))
        }

        ForEach(windowed(model.suspends) { $0.drawnDate }) { pt in
            PointMark(
                x: .value("time", pt.drawnDate),
                y: .value("sgv", pt.sgv)
            )
            .symbol(.square)
            .symbolSize(isSmall ? 22 : 54)
            .foregroundStyle(Color.teal.opacity(0.75))
        }

        ForEach(windowed(model.resumes) { $0.drawnDate }) { pt in
            PointMark(
                x: .value("time", pt.drawnDate),
                y: .value("sgv", pt.sgv)
            )
            .symbol(.square)
            .symbolSize(isSmall ? 22 : 54)
            .foregroundStyle(Color.teal.opacity(0.5))
        }

        ForEach(windowed(model.sensorStarts) { $0.drawnDate }) { pt in
            PointMark(
                x: .value("time", pt.drawnDate),
                y: .value("sgv", pt.sgv)
            )
            .symbol(.cross)
            .symbolSize(isSmall ? 22 : 54)
            .foregroundStyle(Color.indigo.opacity(0.75))
        }

        ForEach(windowed(model.notes) { $0.drawnDate }) { pt in
            PointMark(
                x: .value("time", pt.drawnDate),
                y: .value("sgv", pt.sgv)
            )
            .symbolSize(isSmall ? 22 : 54)
            .foregroundStyle(Color.gray.opacity(0.75))
        }

        ForEach(windowed(model.sensorStates) { $0.drawnDate }) { pt in
            PointMark(
                x: .value("time", pt.drawnDate),
                y: .value("sgv", pt.sgv)
            )
            .symbol(.triangle)
            .symbolSize(isSmall ? 22 : 54)
            .foregroundStyle(Color.orange.opacity(0.85))
        }
    }

    @ChartContentBuilder
    private var priorDayTimeRuleMarks: some ChartContent {
        ForEach(model.priorDayTimeMarkers.filter { $0 >= windowStart && $0 <= windowEnd }, id: \.self) { d in
            RuleMark(x: .value("same time on prior day", d))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: isSmall ? [2, 2] : [2, 5]))
                .foregroundStyle(Color.orange.opacity(isSmall ? 1 : 0.5))
        }
    }

    @ChartContentBuilder
    private var ruleMarks: some ChartContent {
        RuleMark(y: .value("low", model.lowLine))
            .lineStyle(StrokeStyle(lineWidth: 2))
            .foregroundStyle(Color.red.opacity(0.5))

        RuleMark(y: .value("high", model.highLine))
            .lineStyle(StrokeStyle(lineWidth: 2))
            .foregroundStyle(Color.yellow.opacity(0.5))

        profileTargetMarks

        if model.now >= windowStart, model.now <= windowEnd {
            RuleMark(x: .value("now", model.now))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(Color.gray.opacity(0.6))
        }

        if model.show30Min, let d = model.thirtyMinMark, d >= windowStart, d <= windowEnd {
            RuleMark(x: .value("30m", d))
                .lineStyle(StrokeStyle(lineWidth: 0.5))
                .foregroundStyle(Color.blue.opacity(0.7))
        }
        if model.show90Min, let d = model.ninetyMinMark, d >= windowStart, d <= windowEnd {
            RuleMark(x: .value("90m", d))
                .lineStyle(StrokeStyle(lineWidth: 0.5))
                .foregroundStyle(Color.orange.opacity(0.7))
        }
        if model.showDIA {
            ForEach(model.diaMarkers.filter { $0 >= windowStart && $0 <= windowEnd }, id: \.self) { d in
                RuleMark(x: .value("dia", d))
                    .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                    .foregroundStyle(Color.gray.opacity(0.5))
            }
        }
        if model.showMidnight {
            midnightRuleMarks
        }
    }

    /// The profile's BG target in muted green, stepping where the schedule changes. A target range (Loop) draws
    /// its top as a second line.
    @ChartContentBuilder
    private var profileTargetMarks: some ChartContent {
        let points = windowedLine(model.profileTarget) { $0.date }
        ForEach(points) { pt in
            LineMark(
                x: .value("time", pt.date),
                y: .value("target", pt.low),
                series: .value("series", "profileTargetLow")
            )
            .lineStyle(StrokeStyle(lineWidth: 2))
            .foregroundStyle(Color.green.opacity(0.5))
        }
        if points.contains(where: { $0.high > $0.low }) {
            ForEach(points) { pt in
                LineMark(
                    x: .value("time", pt.date),
                    y: .value("target", pt.high),
                    series: .value("series", "profileTargetHigh")
                )
                .lineStyle(StrokeStyle(lineWidth: 2))
                .foregroundStyle(Color.green.opacity(0.5))
            }
        }
    }

    @ChartContentBuilder
    private var midnightRuleMarks: some ChartContent {
        ForEach(model.midnightMarkers.filter { $0 >= windowStart && $0 <= windowEnd }, id: \.self) { d in
            RuleMark(x: .value("midnight", d))
                .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [5, 3]))
                .foregroundStyle(Color.teal.opacity(0.6))
        }
    }
}

// MARK: - Pinned y-axis overlay

/// Renders only the y-axes — BG values trailing, basal rates leading — at a
/// fixed position over the scrolling canvas, plus a phantom x-axis label that
/// reserves exactly the height of the canvas's hour labels so both plots end
/// at the same y. Also reports its plot frame so the shell's selection
/// overlay shares the same value-to-pixel mapping.
private struct StaticYAxisOverlay: View, Equatable {
    let generation: Int
    let maxBG: Double
    let maxBasal: Double

    private var basalScale: Double {
        guard maxBasal > 0 else { return 0 }
        return maxBG / maxBasal
    }

    private var leadingBasalTicks: [Double] {
        guard basalScale > 0 else { return [] }
        let ticks = stride(from: 0.0, through: maxBasal, by: max(0.5, maxBasal / 4))
            .map { $0 * basalScale }
        return Array(ticks)
    }

    var body: some View {
        Chart {
            // Invisible content at the domain corners so the scales resolve
            // and the plot (and with it the axes) materializes.
            PointMark(x: .value("edge", 0.0), y: .value("min", 0.0))
                .opacity(0)
            PointMark(x: .value("edge", 1.0), y: .value("max", maxBG))
                .opacity(0)
        }
        .chartXScale(domain: 0 ... 1)
        .chartYScale(domain: 0 ... chartYDomainUpperBound(maxBG))
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: [0.5]) { _ in
                AxisValueLabel {
                    Text("00").font(.footnote).foregroundStyle(.clear)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisTick()
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(Localizer.toDisplayUnits(String(v)))
                    }
                }
            }
            AxisMarks(position: .leading, values: leadingBasalTicks) { value in
                AxisTick()
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        let rate = basalScale > 0 ? v / basalScale : 0
                        Text(String(format: "%.1fU", rate))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Color.clear.preference(
                    key: PlotFramePreferenceKey.self,
                    value: proxy.plotFrame.map { geo[$0] } ?? .zero
                )
            }
        }
    }
}

/// Only the main chart's axis overlay reports a frame; siblings that report
/// nothing must not reset it to zero.
private struct PlotFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

/// Rendered size of the visible selection pill, reported so the shell can
/// clamp its position using the real (wrapped) dimensions.
private struct PillSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

// MARK: - Shared pieces

private struct DownwardTriangle: ChartSymbolShape {
    var perceptualUnitRect: CGRect { CGRect(x: 0, y: 0, width: 1, height: 1) }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct PillLabel: View {
    /// One entry per selected item. A lone entry keeps its multi-line layout;
    /// several stack as compact one-line-per-item rows so the pill stays
    /// readable over a busy cluster.
    let texts: [String]
    let maxWidth: CGFloat
    /// The pill opens a Treatments list entry when tapped; it then fills blue.
    var showsLink = false
    /// Fixed pill size; nil lets the pill hug its text.
    var size: CGSize? = nil
    /// Fill of a linked pill.
    var linkColor: Color = .blue
    /// Who sent this remote bolus, meal or override: their face sits on the pill's corner.
    var sender: String? = nil

    /// Dark text on green, which is too light for white text.
    private var linkTextColor: Color { linkColor == .green ? .black : .white }

    var body: some View {
        HStack(spacing: 5) {
            content
            if showsLink {
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(linkTextColor)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .frame(width: size?.width, height: size?.height)
        .clipped()
        .background(
            RoundedRectangle(cornerRadius: showsLink ? 8 : 6)
                .fill(showsLink ? linkColor : Color(.secondarySystemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: showsLink ? 8 : 6)
                        .strokeBorder(
                            showsLink ? Color.white.opacity(0.55) : Color.primary,
                            lineWidth: showsLink ? 1 : 0.5
                        )
                )
        )
        .shadow(
            color: showsLink ? Color.black.opacity(0.4) : .clear,
            radius: showsLink ? 2 : 0,
            y: showsLink ? 1 : 0
        )
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: PillSizePreferenceKey.self, value: geo.size)
            }
        )
        // Outside the measured size, so the pill keeps its fixed size.
        .overlay(alignment: .topLeading) {
            if let sender {
                SenderAvatarView(name: sender, size: 34)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                    .offset(x: -13, y: -13)
                    .accessibilityLabel("Sent by \(sender)")
            }
        }
        // Transparent flexible container: it caps the width the text can
        // wrap to, while the visible pill above still hugs its content.
        .frame(maxWidth: maxWidth)
    }

    @ViewBuilder
    private var content: some View {
        if texts.count == 1 {
            // Bound pathological texts; a note this long is better read in
            // Nightscout than on a chart pill.
            entry(texts[0], lineLimit: 10)
        } else {
            VStack(spacing: 3) {
                ForEach(texts.indices, id: \.self) { index in
                    if index > 0 {
                        // Fixed-width hairline: a Divider would greedily
                        // stretch the hugging pill to its max width.
                        Rectangle()
                            .fill(Color.primary.opacity(0.25))
                            .frame(width: 46, height: 0.5)
                    }
                    // Stacked items collapse to "Bolus 2.5U 14:32" rows.
                    entry(texts[index].replacingOccurrences(of: "\n", with: " "), lineLimit: 4)
                }
            }
        }
    }

    private func entry(_ text: String, lineLimit: Int) -> some View {
        Text(text)
            .font(.caption)
            .foregroundColor(showsLink ? linkTextColor : .primary)
            .multilineTextAlignment(.center)
            .lineLimit(lineLimit)
            // Shrink a little rather than be cut off by the fixed-size pill
            // (a long meal name).
            .minimumScaleFactor(0.75)
    }
}
