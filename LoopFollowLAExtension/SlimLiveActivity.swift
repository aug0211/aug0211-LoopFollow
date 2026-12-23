// LoopFollow
// SlimLiveActivity.swift

// Fork-only Slim Live Activity (Sweet Dreams layout) and the lock screen card
// color. Kept out of LoopFollowLiveActivity.swift, which only routes here, so
// upstream changes there merge cleanly.

#if !targetEnvironment(macCatalyst)
    import ActivityKit
#endif
import CoreText
import SwiftUI
import UIKit
import WidgetKit

// MARK: - Slim Dynamic Island

#if !targetEnvironment(macCatalyst) // Fork: Live Activity only; the Mac widget uses the views outside these
func makeSlimDynamicIsland(context: ActivityViewContext<GlucoseLiveActivityAttributes>) -> DynamicIsland {
    let snapshot = context.state.snapshot
    let tap = URL(string: "\(AppGroupID.urlScheme)://la-tap")!

    // Past its stale date, the time since the reading reads STALE in each region.
    let stale = context.isStale
    // Fork: with the Standard style, a meal reminder counting down takes the right side.
    let meal = MealCountdownLA.shown(context.state)

    return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
            Link(destination: tap) {
                SlimExpandedLeadingView(snapshot: snapshot)
                    .overlay(SlimRenewalOverlay(show: snapshot.showRenewalOverlay))
            }
            .id(context.state.seq)
            .environment(\.laActivityStale, stale)
        }
        DynamicIslandExpandedRegion(.trailing) {
            Link(destination: tap) {
                Group {
                    if let meal {
                        MealCountdownIsland(meal: meal, font: SlimMetrics.expandedFont)
                            .padding(.trailing, SlimMetrics.expandedTopTrailingInset)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    } else {
                        SlimExpandedTrailingView(snapshot: snapshot)
                    }
                }
                .overlay(SlimRenewalOverlay(show: snapshot.showRenewalOverlay))
            }
            .id(context.state.seq)
            .environment(\.laActivityStale, stale)
        }
        DynamicIslandExpandedRegion(.bottom) {
            Link(destination: tap) {
                SlimExpandedBottomView(snapshot: snapshot)
                    .overlay(SlimRenewalOverlay(show: snapshot.showRenewalOverlay, showText: true))
            }
            .id(context.state.seq)
            .environment(\.laActivityStale, stale)
        }
    } compactLeading: {
        SlimCompactLeadingView(snapshot: snapshot)
            .id(context.state.seq)
            .environment(\.laActivityStale, stale)
    } compactTrailing: {
        Group {
            if let meal {
                MealCountdownIsland(meal: meal, font: SlimMetrics.islandFont)
            } else {
                SlimCompactTrailingView(snapshot: snapshot)
            }
        }
        .id(context.state.seq)
        .environment(\.laActivityStale, stale)
    } minimal: {
        SlimMinimalView(snapshot: snapshot)
            .id(context.state.seq)
            .environment(\.laActivityStale, stale)
    }
    // The system's neutral keyline, as Sweet Dreams has.
    .keylineTint(nil)
    // Own side margins so the measured Sweet Dreams insets (SlimMetrics.expanded*)
    // land in the same place on every iPhone.
    .contentMargins(.horizontal, SlimMetrics.expandedMargin, for: .expanded)
}
#endif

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
    /// One gap between the lock screen's parts: BG, arrow and the small value; either side
    /// of the graph; the stack and the large slot.
    static let gap: CGFloat = 6
    static let leftSpacing: CGFloat = gap

    static let glucoseFont = Font.system(size: 34, weight: .bold)
    static let smallValueFont = Font.system(size: 20, weight: .semibold)
    static let detailFont = Font.system(size: 13, weight: .semibold)

    /// The lock screen's right side: slot 2 large, slots 3 and 4 stacked beside it.
    /// UIFont gives the cap heights the stack is spaced by.
    static let rightLargeUIFont = UIFont.systemFont(ofSize: 27, weight: .regular)
    static let rightStackUIFont = UIFont.systemFont(ofSize: 12, weight: .semibold)
    static let rightLargeFont = Font(rightLargeUIFont as CTFont)
    static let rightStackFont = Font(rightStackUIFont as CTFont)
    static let rightGap: CGFloat = gap
    /// With the stack's last baseline on the large slot's, its first line's cap top
    /// meets the large slot's cap top.
    static let rightStackSpacing: CGFloat =
        (rightLargeUIFont.capHeight - rightStackUIFont.capHeight) - rightStackUIFont.lineHeight
    /// The large slot's digits while it ticks: tabular, as `SlimSlots` sets them.
    static let rightLargeDigitsUIFont = UIFont.monospacedDigitSystemFont(ofSize: rightLargeUIFont.pointSize, weight: .regular)

    /// The digit the time since reading has spare while it is under 10 minutes: it is sized
    /// by "00:00" (or "00m" on the dimmed screen), so it can tick past 10:00 between updates.
    static func spareTimerWidth(_ slot: SlimSlotOption, _ s: GlucoseSnapshot) -> CGFloat {
        guard slot == .timeSinceReading, Date().timeIntervalSince(s.updatedAt) < 10 * 60 else { return 0 }
        return ("0" as NSString).size(withAttributes: [.font: rightLargeDigitsUIFont]).width
    }

    static let detailOpacity: Double = 0.85
    static let detailSeparator = " · "
    /// Between a value and its unit: "2.4 U", "15 g".
    static let unitSpacing = " "
    /// The same in the Dynamic Island, where width is scarce: "2.4U", "15g".
    static let islandUnitSpacing = ""
    /// Gap above the override and temp target strip.
    static let adjustmentsSpacing: CGFloat = 6
    /// The strip: purple while an override is on, as the main screen's
    /// override band, otherwise the island bar's gray.
    static let overrideFill = Color.purple.opacity(0.6)
    static let stripCornerRadius: CGFloat = 4
    static let stripHorizontalPadding: CGFloat = 8
    static let stripVerticalPadding: CGFloat = 3

    /// Compact and minimal Dynamic Island text.
    static let islandFont = Font.system(size: 14.5, weight: .medium)
    /// `islandFont`, for measuring.
    static let islandUIFont = UIFont.systemFont(ofSize: 14.5, weight: .medium)

    /// Optional sparkline in the card's middle: as tall as the BG line.
    static let lockScreenGraphHeight: CGFloat = 40
    static let lockScreenGraphGap: CGFloat = gap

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

    /// The expanded island tops out near 160 pt; with the top row this leaves
    /// about 80 pt below it, so graph, gap and bar add up to 78.
    static let expandedGraphHeight: CGFloat = 42
    static let expandedGraphToBar: CGFloat = 6

    static let barFont = Font.system(size: 15, weight: .semibold)
    static let barFill = Color.white.opacity(0.14)
    static let barHorizontalPadding: CGFloat = 16
    static let barVerticalPadding: CGFloat = 6

    /// Least room between two of the graph's dotted guides.
    static let graphGuideSpacing: CGFloat = 14
}

#if !targetEnvironment(macCatalyst) // Fork: Live Activity only; the Mac widget uses the views outside these
/// One-row card: BG, arrow and a small value on the left; a time and a
/// detail line on the right. Which data fills each slot is set in Settings.
/// An active override or temp target adds a left-aligned strip underneath,
/// purple while an override is on.
struct SlimLockScreenView: View {
    let state: GlucoseLiveActivityAttributes.ContentState
    /// Past its stale date: the time since the reading reads STALE.
    @Environment(\.laActivityStale) private var stale

    var body: some View {
        let s = state.snapshot
        let slots = LAAppGroupSettings.slimLockScreenSlots()

        VStack(spacing: SlimMetrics.adjustmentsSpacing) {
            HStack(alignment: .center, spacing: 0) {
                HStack(alignment: .center, spacing: SlimMetrics.leftSpacing) {
                    Text(LAFormat.glucose(s))
                        .font(SlimMetrics.glucoseFont)
                        .layoutPriority(2)

                    Text(LAFormat.trendArrow(s))
                        .font(SlimMetrics.glucoseFont)
                        .layoutPriority(2)

                    SlimSlots([slots[0]], s, unitSpacing: SlimMetrics.unitSpacing, prefix: "(", suffix: ")", alignment: .leading)
                        .font(SlimMetrics.smallValueFont)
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

                // Slots 3 and 4 stacked, then slot 2 large at the far right, spaced so
                // the stack's top and bottom meet the large slot's: "2.4 U / 15 g  4:59".
                HStack(alignment: .lastTextBaseline, spacing: SlimMetrics.rightGap) {
                    VStack(alignment: .leading, spacing: SlimMetrics.rightStackSpacing) {
                        SlimSlots([slots[2]], s, unitSpacing: SlimMetrics.unitSpacing, alignment: .leading)
                        SlimSlots([slots[3]], s, unitSpacing: SlimMetrics.unitSpacing, alignment: .leading)
                    }
                    .font(SlimMetrics.rightStackFont)
                    .foregroundStyle(.white.opacity(SlimMetrics.detailOpacity))
                    .trimmedToCaps(SlimMetrics.rightStackUIFont)

                    // Time since reading keeps the full width of "00:00" (or "0:00:00"). While
                    // it reads a digit shorter, the spare digit sits in the card's margin, so
                    // the stack keeps the one gap, and past 10:00 before the next update the
                    // time grows into the margin, not into the stack. STALE in its place takes
                    // the width it needs.
                    let spare = stale ? 0 : SlimMetrics.spareTimerWidth(slots[1], s)
                    SlimSlots([slots[1]], s, unitSpacing: SlimMetrics.unitSpacing, alignment: spare > 0 ? .leading : .trailing)
                        .font(SlimMetrics.rightLargeFont)
                        .foregroundStyle(.white)
                        .trimmedToCaps(SlimMetrics.rightLargeUIFont)
                        .padding(.trailing, -spare)
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }

            let adjustments = SlimAdjustments(snapshot: s)
            if adjustments.isActive {
                SlimAdjustmentsView(snapshot: s)
                    .font(SlimMetrics.detailFont)
                    .foregroundStyle(.white)
                    .padding(.horizontal, SlimMetrics.stripHorizontalPadding)
                    .padding(.vertical, SlimMetrics.stripVerticalPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: SlimMetrics.stripCornerRadius, style: .continuous)
                            .fill(adjustments.overrideName != nil ? SlimMetrics.overrideFill : SlimMetrics.barFill)
                    )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, SlimMetrics.horizontalPadding)
        .padding(.vertical, SlimMetrics.verticalPadding)
        .overlay(NotLoopingCardOverlay(snapshot: s))
        .overlay(RenewalCardOverlay(show: s.showRenewalOverlay))
    }
}
#endif

// MARK: - Override and temp target

/// Active override and temp target: "Exercise 0:45 · TT 110 0:30".
private struct SlimAdjustments {
    let snapshot: GlucoseSnapshot

    /// Above this remaining time the countdown is left out, as on the Standard card.
    static let countdownMaxRemaining: TimeInterval = 2 * 3600

    /// Ends already past are stale data waiting for the next refresh.
    var overrideEnd: Date? {
        guard let t = snapshot.overrideEndAt, t > Date().timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    var tempTargetEnd: Date? {
        guard let t = snapshot.tempTargetEndAt, t > Date().timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    /// A name with no end runs until cancelled; a timed override past its end is hidden.
    var overrideName: String? {
        guard let name = snapshot.override else { return nil }
        if snapshot.overrideEndAt != nil, overrideEnd == nil { return nil }
        return name
    }

    var tempTargetText: String? {
        guard tempTargetEnd != nil else { return nil }
        return LAFormat.tempTargetValue(snapshot)
    }

    var isActive: Bool {
        overrideName != nil || tempTargetText != nil
    }
}

/// One line; the name truncates first. Nothing when there is nothing to show.
private struct SlimAdjustmentsView: View {
    let snapshot: GlucoseSnapshot
    /// Shown in the override's place while none is on, such as the profile name.
    var fallbackName: String?

    @Environment(\.isLuminanceReduced) private var reduced

    var body: some View {
        let a = SlimAdjustments(snapshot: snapshot)
        let name = a.overrideName ?? fallbackName
        if name != nil || a.tempTargetText != nil {
            HStack(spacing: 5) {
                if let name {
                    Text(name)
                    if a.overrideName != nil, let end = a.overrideEnd,
                       end.timeIntervalSinceNow <= SlimAdjustments.countdownMaxRemaining
                    {
                        countdown(to: end)
                    }
                }
                if name != nil, a.tempTargetText != nil {
                    Text("·")
                        .foregroundStyle(.white.opacity(0.5))
                        .fixedSize()
                }
                if let tt = a.tempTargetText, let end = a.tempTargetEnd {
                    Text("TT \(tt)")
                        .fixedSize()
                    if end.timeIntervalSinceNow <= SlimAdjustments.countdownMaxRemaining {
                        countdown(to: end)
                    }
                }
            }
            .lineLimit(1)
        }
    }

    private func countdown(to end: Date) -> some View {
        let hours = end.timeIntervalSinceNow >= 3600
        return SizedByTemplate(
            text: reduced ? SlimFormat.minutes(.dateRange(endingAt: end))
                : Text(timerInterval: Date() ... end, countsDown: true),
            template: Text(SlimFormat.template(hours: hours, reduced: reduced)),
            alignment: .leading
        )
        .fixedSize()
    }
}

// MARK: - Slim Dynamic Island (compact)

#if !targetEnvironment(macCatalyst) // Fork: Live Activity only; the Mac widget uses the views outside these
/// "87 (-4)": BG and the chosen value in parentheses, or as much of it as leaves
/// the status bar clock in view (`SlimIslandFit`).
private struct SlimCompactLeadingView: View {
    let snapshot: GlucoseSnapshot

    @Environment(\.isLuminanceReduced) private var reduced
    @Environment(\.laActivityStale) private var stale

    var body: some View {
        if snapshot.isNotLooping {
            Text("⚠️")
                .font(.system(size: 14))
        } else {
            let slot = LAAppGroupSettings.slimDynamicIslandSlots()[0]
            let forms = SlimCompactForm.all(arrow: LAAppGroupSettings.slimCompactArrow())
            let fit = SlimIslandFit.choose(from: forms, limit: SlimIslandFit.leadingLimit()) {
                SlimIslandFit.width(slimCompactLeadingString(snapshot, slot, $0, reduced: reduced, stale: stale))
            }
            // One text at its own width, as the right side has, which iOS sizes the island to.
            // With a second, narrower text to fall back on (ViewThatFits) the island had two
            // widths to choose from, and a screenshot had it showing the BG alone, cut at the
            // island's own edge. The gap keeps the text clear of the camera.
            text(slot, fit.form)
                .fixedSize()
                .padding(.trailing, fit.gap)
        }
    }

    @ViewBuilder
    private func text(_ slot: SlimSlotOption, _ form: SlimCompactForm) -> some View {
        let text = slimCompactLeadingText(snapshot, slot, form, reduced: reduced, stale: stale)
        Group {
            if form.value, slot.ticks {
                // Sized by a stand-in, so the island gets the real width.
                SizedByTemplate(text: text,
                                template: slimCompactLeadingText(snapshot, slot, form, reduced: reduced, template: true,
                                                                 stale: stale),
                                alignment: .leading)
            } else {
                text
            }
        }
        .font(SlimMetrics.islandFont)
        .foregroundStyle(.white)
        .lineLimit(1)
    }
}

/// "72g 2.4U": the two chosen values with their units.
private struct SlimCompactTrailingView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        if snapshot.isNotLooping {
            Text("Not Looping")
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
        } else {
            let slots = LAAppGroupSettings.slimDynamicIslandSlots()
            SlimSlots([slots[1], slots[2]], snapshot, unitSpacing: SlimMetrics.islandUnitSpacing, alignment: .trailing)
                .font(SlimMetrics.islandFont)
                .foregroundStyle(.white)
                .lineLimit(1)
        }
    }
}
#endif

/// One way to write the compact island's left side. Text never shrinks: when it
/// doesn't fit, the arrow goes first, then the parentheses, then the gap kept
/// before the camera (`SlimIslandFit.cameraGap`), then the value.
private struct SlimCompactForm {
    var arrow = false
    var value = true
    var parentheses = true

    static let glucoseOnly = SlimCompactForm(value: false, parentheses: false)

    /// Widest first.
    static func all(arrow: Bool) -> [SlimCompactForm] {
        (arrow ? [SlimCompactForm(arrow: true)] : []) + [SlimCompactForm(), SlimCompactForm(parentheses: false), glucoseOnly]
    }
}

/// "87 ↘︎ (-4)", "87 (-4)", "87 -4" or "87".
private func slimCompactLeadingText(_ s: GlucoseSnapshot, _ slot: SlimSlotOption, _ form: SlimCompactForm,
                                    reduced: Bool, template: Bool = false, stale: Bool = false) -> Text
{
    var text = Text(LAFormat.glucose(s))
    if form.arrow {
        text = text + Text(" ") + Text(LAFormat.trendArrow(s))
    }
    guard form.value, !slot.isEmpty else { return text }
    let value = slot == .metric(.delta) ? islandDelta(s).text
        : slimText(slot, s, unitSpacing: SlimMetrics.islandUnitSpacing, clock24h: LAAppGroupSettings.slimClock24h(),
                   reduced: reduced, template: template, stale: stale)
    return form.parentheses ? text + Text(" (") + value + Text(")") : text + Text(" ") + value
}

/// The same as a string to measure, a ticking value as its stand-in.
private func slimCompactLeadingString(_ s: GlucoseSnapshot, _ slot: SlimSlotOption, _ form: SlimCompactForm,
                                      reduced: Bool, stale: Bool = false) -> String
{
    var text = LAFormat.glucose(s)
    if form.arrow {
        text += " " + LAFormat.trendArrow(s)
    }
    guard form.value, !slot.isEmpty else { return text }
    let value = slot == .metric(.delta) ? islandDelta(s).string
        : slimString(slot, s, unitSpacing: SlimMetrics.islandUnitSpacing, clock24h: LAAppGroupSettings.slimClock24h(),
                     reduced: reduced, stale: stale)
    return form.parentheses ? text + " (" + value + ")" : text + " " + value
}

/// The delta in the compact island, its sign raised 1 pt to the middle of the digits: the font's
/// plus and minus sit lower and look smaller beside them. A true minus, as wide as the plus.
private func islandDelta(_ s: GlucoseSnapshot) -> (text: Text, string: String) {
    let raw = LAFormat.delta(s)
    guard let first = raw.first, first == "+" || first == "-" else { return (Text(raw), raw) }
    let sign = first == "+" ? "+" : "\u{2212}"
    let digits = String(raw.dropFirst())
    return (Text(sign).baselineOffset(1) + Text(digits), sign + digits)
}

/// How wide the compact island's left side can get with the status bar clock still
/// in view. iOS widens the island to fit whatever it shows and hides the clock once
/// the island comes too close, so nothing else limits it.
///
/// Measured on a 402 pt wide iPhone: at 2:20 the clock showed beside "47 ↘︎ (-5)",
/// and an island reaching about 4 pt further left hid it. The limit follows the
/// clock's width ("12:00" is wider than "2:20"), gains half of any extra screen
/// width and keeps half a point to spare.
///
/// Later screenshots of that iPhone had the left side's last character cut at the
/// camera, with the clock in view and the island wide enough for the text: iOS drew
/// the text 2 to 3 pt further right than the room it had sized for it ("151 (+2)",
/// "70 (-9)" and "170 -15" alike), which left that much more at the island's outer
/// end than the right side has. So the text keeps `cameraGap` free at its camera end.
private enum SlimIslandFit {
    private static let clockFont = UIFont.systemFont(ofSize: 17, weight: .semibold)

    /// Kept free between the left side's text and the camera, and counted in its width.
    static let cameraGap: CGFloat = 4

    /// The widest of `forms` (widest first) that fits in `limit` with `cameraGap`, and the gap
    /// it keeps. Where no form with the value does, the narrowest of them that fits without the
    /// whole gap is kept, with what is left of it: a character shaved at the camera says more
    /// than no value. Else the BG alone. Text and gap together never pass `limit`.
    static func choose(from forms: [SlimCompactForm], limit: CGFloat,
                       width: (SlimCompactForm) -> CGFloat) -> (form: SlimCompactForm, gap: CGFloat)
    {
        if let roomy = forms.first(where: { $0.value && width($0) + cameraGap <= limit }) {
            return (roomy, cameraGap)
        }
        let tight = forms.last(where: { $0.value && width($0) <= limit }) ?? .glucoseOnly
        return (tight, min(cameraGap, max(limit - width(tight), 0)))
    }

    static func width(_ string: String, _ font: UIFont = SlimMetrics.islandUIFont) -> CGFloat {
        (string as NSString).size(withAttributes: [.font: font]).width
    }

    /// The widest left side for now and the next 15 minutes.
    static func leadingLimit(now: Date = Date()) -> CGFloat {
        let screen = UIScreen.main.bounds
        let screenWidth = min(screen.width, screen.height)
        // Less room while the clock is wider than "2:20", more while it is narrower.
        let clockSlack = width("2:20", clockFont) - widestClock(now)
        // A screen size that can't be right counts as the measured phone's.
        let extraWidth = screenWidth >= 320 ? (screenWidth - 402) / 2 : 0
        return width("47 \u{2198}\u{FE0E} (-5)") + clockSlack + extraWidth - 0.5
    }

    /// The clock at its widest this hour, and next hour when it is near.
    private static func widestClock(_ now: Date) -> CGFloat {
        let calendar = Calendar.current
        let hours = Set([now, now.addingTimeInterval(15 * 60)].map { calendar.component(.hour, from: $0) })
        return hours.map { width(clockHour($0) + ":" + widestMinutes, clockFont) }.max() ?? 0
    }

    /// "9" or "12"; "09" or "21" with a 24-hour clock.
    private static func clockHour(_ hour: Int) -> String {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        return format.contains("H") || format.contains("k") ? String(format: "%02d", hour) : String((hour + 11) % 12 + 1)
    }

    private static let widestMinutes = (0 ..< 60).map { String(format: "%02d", $0) }
        .max { width($0, clockFont) < width($1, clockFont) } ?? "00"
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
            if !snapshot.isNotLooping {
                SlimSlots([slot], snapshot, unitSpacing: SlimMetrics.islandUnitSpacing, prefix: "(", suffix: ")", alignment: .leading)
            }
        }
        .font(SlimMetrics.expandedFont)
        .foregroundStyle(.white)
        .lineLimit(1)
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
            SlimSlots([slot], snapshot, unitSpacing: SlimMetrics.islandUnitSpacing, alignment: .trailing)
                .foregroundStyle(.white)
            if slot.ticks {
                Image(systemName: "timer")
                    .foregroundStyle(.white)
            }
        }
        .font(SlimMetrics.expandedFont)
        .lineLimit(1)
        .padding(.trailing, SlimMetrics.expandedTopTrailingInset)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// Graph above a rounded bar: "Default ... 2.4U · 80g", the profile name on
/// the left. An active override takes its place and turns the bar purple:
/// "Exercise 0:45 ... 2.4U · 80g". A temp target follows either.
private struct SlimExpandedBottomView: View {
    let snapshot: GlucoseSnapshot

    var body: some View {
        let lockSlots = LAAppGroupSettings.slimLockScreenSlots()
        let looping = !snapshot.isNotLooping
        let slots: [SlimSlotOption] = looping ? [lockSlots[2], lockSlots[3]] : []
        let adjustments = SlimAdjustments(snapshot: snapshot)
        let profile = snapshot.profileName.flatMap { $0.isEmpty ? nil : $0 }
        let hasLeft = looping && (adjustments.isActive || profile != nil)
        let hasValues = !looping || slots.contains { !$0.isEmpty }
        let overrideOn = looping && adjustments.overrideName != nil
        let readings = LAAppGroupSettings.islandGraph() ? slimGraphReadings(snapshot) : nil

        VStack(spacing: SlimMetrics.expandedGraphToBar) {
            ExpandedIslandGraph(readings: readings, unit: snapshot.unit, height: SlimMetrics.expandedGraphHeight,
                                trailingInset: SlimMetrics.expandedBottomInset)

            if hasLeft || hasValues {
                HStack(spacing: 8) {
                    if hasLeft {
                        SlimAdjustmentsView(snapshot: snapshot, fallbackName: profile)
                    }
                    Spacer(minLength: 0)
                    if looping {
                        SlimSlots(slots, snapshot, separator: SlimMetrics.detailSeparator,
                                  unitSpacing: SlimMetrics.islandUnitSpacing, alignment: .trailing)
                            .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text("Loop has not reported in 15+ minutes")
                    }
                }
                .font(SlimMetrics.barFont)
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, SlimMetrics.barHorizontalPadding)
                .padding(.vertical, SlimMetrics.barVerticalPadding)
                .background(Capsule().fill(overrideOn ? SlimMetrics.overrideFill : SlimMetrics.barFill))
                .padding(.horizontal, SlimMetrics.expandedBottomInset)
            }
        }
    }
}

// MARK: - Standard graph

/// Full-width sparkline under the Standard card's top row, when Graph is on.
struct StandardGraphRow: View {
    let snapshot: GlucoseSnapshot
    /// In the Mac's BG widget, which keeps its own heights.
    var onMac = false

    var body: some View {
        if LAAppGroupSettings.lockScreenGraph() {
            LoopFollowSparkline(readings: slimGraphReadings(snapshot), unit: snapshot.unit)
                .frame(maxWidth: .infinity)
                .frame(height: StandardMetrics.graphHeight(snapshot, onMac: onMac))
        }
    }
}

// MARK: - Expanded island graph

/// The expanded island's sparkline; nothing while its Graph setting is off (readings nil).
private struct ExpandedIslandGraph: View {
    let readings: [LARecentReadings.Reading]?
    let unit: GlucoseSnapshot.Unit
    let height: CGFloat
    let trailingInset: CGFloat

    var body: some View {
        if let readings {
            LoopFollowSparkline(readings: readings, unit: unit)
                .frame(height: height)
                .padding(.trailing, trailingInset)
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
/// Read once per render by the view that holds the graphs.
private func slimGraphReadings(_ s: GlucoseSnapshot) -> [LARecentReadings.Reading] {
    let current = LARecentReadings.Reading(snapshot: s)
    let saved = LARecentReadings.load()
    let readings = LARecentReadings.combine(saved, [current])
    // Written only when the reading on screen isn't saved yet, so once per update.
    if readings != saved {
        LARecentReadings.merge([current])
    }
    return readings
}

/// Catmull-Rom control points for the curve from points[i] to points[i + 1],
/// as the watch complication draws it.
private func catmullRomControls(_ p: [CGPoint], _ i: Int) -> (CGPoint, CGPoint) {
    let p0 = p[max(i - 1, 0)]
    let p1 = p[i]
    let p2 = p[min(i + 1, p.count - 1)]
    let p3 = p[min(i + 2, p.count - 1)]
    return (CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
            CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
}

/// BG in the user's unit, for graph positions and labels.
private func graphValue(_ mgdl: Double, _ unit: GlucoseSnapshot.Unit) -> Double {
    unit == .mmol ? GlucoseConversion.toMmol(mgdl) : mgdl
}

/// The Apple Watch rectangular complication's sparkline: up to 3 hours,
/// Catmull-Rom segments colored by BG over a fading gradient fill, the line
/// thickening and brightening toward now with a glow around it, over dotted
/// guides, and a light on the newest reading, as on CarPlay. No labels: the
/// line spans the full width and only its first few points fade in.
private struct LoopFollowSparkline: View {
    let readings: [LARecentReadings.Reading]
    let unit: GlucoseSnapshot.Unit
    /// In one color the fill under the line is as white as the line: it is drawn fainter.
    @Environment(\.laMonochrome) private var monochrome

    private static let window: TimeInterval = 3 * 3600
    private static let topInset: CGFloat = 7
    private static let bottomInset: CGFloat = 4
    /// The light on the newest reading, at full size; smaller on a short graph.
    private static let tipHalo: CGFloat = 6.5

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

    /// Round values inside the range for the dotted guides: the smallest step
    /// that leaves at least `graphGuideSpacing` between them.
    private func guides(height: CGFloat) -> [Double] {
        let r = range
        guard r.max > r.min, height > 0, height.isFinite else { return [] }
        let maxCount = max(1, Int(height / SlimMetrics.graphGuideSpacing) + 1)
        let steps: [Double] = unit == .mmol ? [0.5, 1, 2, 5, 10] : [5, 10, 20, 25, 50, 100]
        for step in steps {
            let first = (r.min / step).rounded(.up) * step
            let values = Array(stride(from: first, through: r.max, by: step))
            let spacing = height * CGFloat(step / (r.max - r.min))
            if values.count <= maxCount, spacing >= SlimMetrics.graphGuideSpacing {
                return values
            }
        }
        return [((r.min + r.max) / 2).rounded()]
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            // The light on the newest reading: full size on the lock screen, smaller in the island.
            let tipScale = min(max(h / 56, 0.55), 1)
            // Room at the right for the whole light.
            let w = max(geo.size.width - Self.tipHalo * tipScale - 1, 1)
            let chartH = h - Self.topInset - Self.bottomInset
            let pts = points
            let r = range
            let end = pts.last?.date ?? 0
            // Under 3 hours of history still fills the width.
            let start = pts.first?.date ?? end - Self.window

            let screen: [CGPoint] = pts.map { p in
                CGPoint(x: Self.x(p.date, start: start, end: end, width: w),
                        y: Self.topInset + Self.y(graphValue(p.mgdl, unit), min: r.min, max: r.max, height: chartH))
            }

            ZStack {
                ForEach(guides(height: chartH), id: \.self) { value in
                    let y = Self.topInset + Self.y(value, min: r.min, max: r.max, height: chartH)

                    Path { path in
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geo.size.width, y: y))
                    }
                    .stroke(style: StrokeStyle(lineWidth: 0.3, dash: [1, 3]))
                    .foregroundColor(.secondary.opacity(0.15))
                }

                if screen.count >= 2 {
                    // One curve, its colors and strength changing along it, so nothing overlaps
                    // itself: the fill, the glow over the newer part, a thin line all along and
                    // a bold line coming in toward now.
                    let curve = Self.curve(screen)
                    let full = geo.size.width
                    let fill = Self.alongLine(screen, pts, width: full, unit: unit) { _ in 0.6 }
                    let glow = Self.alongLine(screen, pts, width: full, unit: unit) { 0.22 * min(max(($0 - 0.2) / 0.5, 0), 1) }
                    let thin = Self.alongLine(screen, pts, width: full, unit: unit) { 0.35 + 0.65 * min($0 * 1.4, 1) }
                    let bold = Self.alongLine(screen, pts, width: full, unit: unit) { min(max(($0 - 0.15) / 0.6, 0), 1) }

                    Self.area(screen, bottom: Self.topInset + chartH)
                        .fill(fill)
                        .mask(LinearGradient(colors: [.white, .white.opacity(0.08)], startPoint: .top, endPoint: .bottom))
                        .opacity(monochrome ? 0.35 : 1)
                    curve.stroke(glow, style: StrokeStyle(lineWidth: 8.5, lineCap: .round, lineJoin: .round))
                    curve.stroke(thin, style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .round))
                    curve.stroke(bold, style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))

                    // The light on the newest reading: a soft glow, a halo, the dot and a bright center.
                    if let tip = screen.last, let newest = pts.last {
                        let tipColor = LACardColor.loopFollowColor(newest.mgdl, unit: unit)
                        let halo = Self.tipHalo * tipScale
                        Circle().fill(tipColor.opacity(0.14)).frame(width: halo * 3.4, height: halo * 3.4).position(tip)
                        Circle().fill(tipColor.opacity(0.32)).frame(width: halo * 2, height: halo * 2).position(tip)
                        Circle().fill(tipColor).frame(width: halo * 1.05, height: halo * 1.05).position(tip)
                        Circle().fill(Color.white).frame(width: halo * 0.46, height: halo * 0.46).position(tip)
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



    /// The whole line as one Catmull-Rom curve through the points.
    private static func curve(_ p: [CGPoint]) -> Path {
        var path = Path()
        guard let first = p.first else { return path }
        path.move(to: first)
        for i in 0 ..< max(p.count - 1, 0) {
            let (c1, c2) = catmullRomControls(p, i)
            path.addCurve(to: p[i + 1], control1: c1, control2: c2)
        }
        return path
    }

    /// The curve closed down to `bottom`: the area under the whole line.
    private static func area(_ p: [CGPoint], bottom: CGFloat) -> Path {
        var path = curve(p)
        guard let first = p.first, let last = p.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: bottom))
        path.addLine(to: CGPoint(x: first.x, y: bottom))
        path.closeSubpath()
        return path
    }

    /// Left to right across `width`, each reading's BG color at its place on the line, at the
    /// strength `strength` gives for how far along it is, from 0 (oldest) to 1 (newest).
    private static func alongLine(_ p: [CGPoint], _ readings: [LARecentReadings.Reading], width: CGFloat,
                                  unit: GlucoseSnapshot.Unit, strength: (Double) -> Double) -> LinearGradient
    {
        let n = min(p.count, readings.count)
        let stops: [Gradient.Stop] = (0 ..< n).map { i in
            let t = Double(i) / Double(max(n - 1, 1))
            let color = LACardColor.loopFollowColor(readings[i].mgdl, unit: unit)
            return .init(color: color.opacity(strength(t)), location: width > 0 ? min(max(p[i].x / width, 0), 1) : 0)
        }
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }

}

// MARK: - Slim formatting

/// Text for one Slim slot. Reading-time slots tick on their own between updates.
/// - Parameter unitSpacing: `SlimMetrics.unitSpacing` ("2.4 U"), or `islandUnitSpacing` ("2.4U") in the Dynamic Island.
/// - Parameter reduced: the dimmed Always-On screen, where timers read "5m" instead of "4:59".
/// - Parameter template: true gives ticking slots a fixed stand-in ("00:00") to size them by.
/// - Parameter stale: the activity is past its stale date; the time since the reading reads STALE.
private func slimText(_ slot: SlimSlotOption, _ s: GlucoseSnapshot, unitSpacing: String, clock24h: Bool,
                      reduced: Bool, template: Bool = false, stale: Bool = false) -> Text
{
    switch slot {
    case .timeSinceReading where stale:
        return Text("STALE")
    case .timeSinceReading where !template:
        return reduced ? SlimFormat.minutes(.dateRange(startingAt: s.updatedAt)) : Text(s.updatedAt, style: .timer)
    case .timeUntilNextReading where !template:
        let next = s.updatedAt.addingTimeInterval(SlimFormat.readingInterval)
        return reduced ? SlimFormat.minutes(.dateRange(endingAt: next))
            : Text(timerInterval: s.updatedAt ... next, countsDown: true)
    default:
        return Text(slimString(slot, s, unitSpacing: unitSpacing, clock24h: clock24h, reduced: reduced))
    }
}

/// A slot as plain text, a ticking one as its stand-in (see `slimText`).
private func slimString(_ slot: SlimSlotOption, _ s: GlucoseSnapshot, unitSpacing: String, clock24h: Bool,
                        reduced: Bool, stale: Bool = false) -> String
{
    switch slot {
    case let .metric(option):
        return SlimFormat.metric(option, s, unitSpacing: unitSpacing)
    case .timeSinceReading where stale:
        return "STALE"
    case .timeSinceReading:
        return SlimFormat.template(hours: Date().timeIntervalSince(s.updatedAt) >= 50 * 60, reduced: reduced)
    case .timeUntilNextReading:
        return reduced ? "0m" : "0:00"
    case .readingTime:
        return SlimFormat.clock(s.updatedAt, clock24h: clock24h)
    }
}

/// Non-empty slots joined by the separator, or nil when every slot is empty.
private func slimJoined(_ slots: [SlimSlotOption], _ s: GlucoseSnapshot, separator: String,
                        unitSpacing: String, clock24h: Bool, reduced: Bool, template: Bool = false,
                        stale: Bool = false) -> Text?
{
    let parts = slots.filter { !$0.isEmpty }
        .map { slimText($0, s, unitSpacing: unitSpacing, clock24h: clock24h, reduced: reduced, template: template,
                        stale: stale) }
    guard let first = parts.first else { return nil }
    return parts.dropFirst().reduce(first) { $0 + Text(separator) + $1 }
}

private extension SlimSlotOption {
    /// Counts on its own between updates.
    var ticks: Bool {
        self == .timeSinceReading || self == .timeUntilNextReading
    }
}

/// Lays `text` out at the width of `template`. A ticking timer otherwise
/// claims all the free width in its row and squeezes its neighbors.
private struct SizedByTemplate: View {
    let text: Text
    let template: Text
    let alignment: Alignment

    var body: some View {
        template
            .hidden()
            .overlay(alignment: alignment) {
                // A timer fills the width it is given; this keeps its digits on the
                // side the slot is aligned to.
                text.multilineTextAlignment(textAlignment)
            }
    }

    private var textAlignment: TextAlignment {
        if alignment.horizontal == .trailing { return .trailing }
        if alignment.horizontal == .leading { return .leading }
        return .center
    }
}

/// Slots joined into one line, with optional text around them, sized safely
/// when one of them ticks. Nothing when every slot is empty.
private struct SlimSlots: View {
    let slots: [SlimSlotOption]
    let snapshot: GlucoseSnapshot
    let separator: String
    let unitSpacing: String
    let prefix: String
    let suffix: String
    let alignment: Alignment
    /// A ticking slot's digits at their natural widths, for the Standard card's time; the room
    /// it takes is still its stand-in's in tabular digits, so its neighbors stay put.
    let naturalDigits: Bool

    @Environment(\.isLuminanceReduced) private var reduced
    /// Past its stale date the time since the reading reads STALE, sized as STALE.
    @Environment(\.laActivityStale) private var stale

    init(_ slots: [SlimSlotOption], _ snapshot: GlucoseSnapshot, separator: String = " ",
         unitSpacing: String, prefix: String = "", suffix: String = "", alignment: Alignment,
         naturalDigits: Bool = false)
    {
        self.slots = slots
        self.snapshot = snapshot
        self.separator = separator
        self.unitSpacing = unitSpacing
        self.prefix = prefix
        self.suffix = suffix
        self.alignment = alignment
        self.naturalDigits = naturalDigits
    }

    var body: some View {
        let clock24h = LAAppGroupSettings.slimClock24h()
        if let text = slimJoined(slots, snapshot, separator: separator, unitSpacing: unitSpacing,
                                 clock24h: clock24h, reduced: reduced, stale: stale)
        {
            let full = Text(prefix) + text + Text(suffix)
            if slots.contains(where: \.ticks) {
                let template = slimJoined(slots, snapshot, separator: separator, unitSpacing: unitSpacing,
                                          clock24h: clock24h, reduced: reduced, template: true, stale: stale) ?? Text("")
                // Tabular digits keep a ticking slot as wide as its stand-in every second.
                SizedByTemplate(text: naturalDigits ? full : full.monospacedDigit(),
                                template: (Text(prefix) + template + Text(suffix)).monospacedDigit(),
                                alignment: alignment)
            } else {
                full
            }
        }
    }
}

private enum SlimFormat {
    /// CGM readings arrive every 5 minutes; "Time until next reading" counts down
    /// from the last reading plus this and holds at 0:00 if the next one is late.
    static let readingInterval: TimeInterval = 300

    /// Rec. to two decimals, or "0" when it rounds to nothing.
    static func recBolus(_ v: Double) -> String {
        abs(v) < 0.005 ? "0" : String(format: "%.2f", v)
    }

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
            return unit(recBolus(v), "U")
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

    /// Stand-in as wide as a timer gets before the next update: "00:00", or
    /// "0:00:00" when it can pass an hour. On the dimmed Always-On screen
    /// "00m" or "0h 00m", to fit `minutes(_:)`.
    static func template(hours: Bool, reduced: Bool) -> String {
        switch (hours, reduced) {
        case (false, false): "00:00"
        case (true, false): "0:00:00"
        case (false, true): "00m"
        case (true, true): "0h 00m"
        }
    }

    /// "5m" or "1h 5m", kept current by the system. Timers show this on the
    /// dimmed Always-On screen, where iOS would cut them to "5 min" and the
    /// "00:00" width would clip it.
    static func minutes(_ range: TimeDataSource<Range<Date>>) -> Text {
        Text(range, format: .components(style: .narrow, fields: [.hour, .minute]))
    }

    /// "2:49 PM" or "14:49".
    static func clock(_ date: Date, clock24h: Bool) -> String {
        (clock24h ? clock24Formatter : clock12Formatter).string(from: date)
    }
}

// MARK: - Standard style

/// The Standard card's measurements. It may be at most 160 pt tall: 11 top, 75 for the grid
/// (the BG and the time under it take less), 6, the graph and 8 bottom leave 60 for the graph.
enum StandardMetrics {
    /// Above the top row on the lock screen: its labels then start about as far from the card's
    /// top edge as its text does from the sides (13 pt and 14 pt). At 8 they were 10 pt from it.
    static let topPadding: CGFloat = 11
    /// The Mac's BG widget is shorter than the lock screen's card, and keeps its top row higher.
    static let macTopPadding: CGFloat = 8
    /// The graph's height with nothing under it: on the lock screen 2 pt under what is left
    /// for it. The Mac's widget keeps its 60.
    static let graphFull: CGFloat = 58
    static let macGraphFull: CGFloat = 60
    /// The graph's least height, with the CGM line and the override strip both under it. The
    /// lock screen's is 3 less than the Mac's, as much as its top padding is more.
    static let graphLeast: CGFloat = 17
    static let macGraphLeast: CGFloat = 20
    static let gridRowSpacing: CGFloat = 4
    /// Between the grid's columns, each as wide as its widest value.
    static let gridColumnSpacing: CGFloat = 12
    /// Least room on each side of the divider.
    static let dividerGap: CGFloat = 8

    /// The card is set in Simple's font, the regular San Francisco, with digits at their natural
    /// widths. BG, arrow and delta, the last two raised so their middles are level with the
    /// BG's, half its cap height up.
    static let glucoseUIFont = UIFont.systemFont(ofSize: 42, weight: .bold)
    static let arrowUIFont = UIFont.systemFont(ofSize: 29, weight: .bold)
    static let deltaUIFont = UIFont.systemFont(ofSize: 26, weight: .semibold)
    static let glucoseFont = Font(glucoseUIFont as CTFont)
    static let arrowFont = Font(arrowUIFont as CTFont)
    static let deltaFont = Font(deltaUIFont as CTFont)
    static let arrowRaise = (glucoseUIFont.capHeight - arrowUIFont.capHeight) / 2
    static let deltaRaise = (glucoseUIFont.capHeight - deltaUIFont.capHeight) / 2
    static let stripFont = Font.system(size: 12, weight: .semibold)
    static let gridLabelFont = Font.system(size: 12, weight: .semibold)
    static let gridValueFont = Font.system(size: 16, weight: .bold)

    /// The time since the reading under the BG: about four fifths of its size, and lighter.
    static let timerUIFont = UIFont.systemFont(ofSize: 34, weight: .regular)
    /// Between the BG's baseline and the time's cap height.
    static let timerGap: CGFloat = 12
    /// How far right of the BG's box to set the time's, so its digits start where the BG's do:
    /// each digit's ink starts a little in from its box, by its own amount. The time's first
    /// digit changes as it ticks; it is lined up as a "0", what it shows as a reading comes in.
    /// STALE in its place is lined up by its "S".
    static func timerIndent(_ s: GlucoseSnapshot, first: String = "0") -> CGFloat {
        inkStart(LAFormat.glucose(s), glucoseUIFont) - inkStart(first, timerUIFont)
    }

    /// Where the first character's ink starts inside its box, in `font`, at its natural width.
    private static func inkStart(_ text: String, _ font: UIFont) -> CGFloat {
        guard let first = text.first else { return 0 }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(first), attributes: [.font: font]))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return bounds.isEmpty || !bounds.minX.isFinite ? 0 : bounds.minX
    }

    /// The graph's full height; 27 less while the override strip shows, and 22 less while the
    /// CGM line shows, down to its least.
    static func graphHeight(_ s: GlucoseSnapshot, onMac: Bool = false) -> CGFloat {
        var height = onMac ? macGraphFull : graphFull
        if SlimAdjustments(snapshot: s).isActive { height -= 27 }
        if s.cgmSensorState != nil { height -= 22 }
        return max(height, onMac ? macGraphLeast : graphLeast)
    }
}

/// The Standard card's top row: BG, arrow and delta on the left; the 2×2 grid against
/// the right edge; the divider midway between the delta and the grid. Where the row is too
/// wide for the card, as with a temp basal in the grid and a two-digit delta, the space
/// around the divider gives way first, then the delta's parentheses go, and only then
/// may the delta shrink a little.
struct StandardTopRow: View {
    let snapshot: GlucoseSnapshot
    let slots: [LiveActivitySlotOption]
    /// The meal reminder counting down, in a pill beside the time since the reading.
    var meal: MealCountdown?

    var body: some View {
        // A pill too wide loses its icon after the delta's parentheses, then gets smaller.
        ViewThatFits(in: .horizontal) {
            row(parentheses: true, pill: .full)
            row(parentheses: false, pill: .full)
            row(parentheses: false, pill: .noIcon)
            row(parentheses: false, pill: .small)
        }
    }

    private func row(parentheses: Bool, pill: MealCountdownPill.Fit) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: StandardMetrics.timerGap) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(LAFormat.glucose(snapshot))
                        .font(StandardMetrics.glucoseFont)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        .allowsTightening(true)
                        .layoutPriority(3)

                    Text(LAFormat.trendArrow(snapshot))
                        .font(StandardMetrics.arrowFont)
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        // Raised so its middle is level with the BG's.
                        .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + StandardMetrics.arrowRaise }

                    StandardDeltaText(snapshot: snapshot, parentheses: parentheses)
                }
                .trimmedToCaps(StandardMetrics.glucoseUIFont)

                // The time since the reading, under the BG; beside it the meal reminder's countdown.
                HStack(alignment: .center, spacing: 10) {
                    StandardTimer(snapshot: snapshot)
                    if let meal {
                        MealCountdownPill(meal: meal, fit: pill)
                    }
                }
            }
            // Ahead of the spacers, which keep only their least while the delta needs room.
            .layoutPriority(1)

            // Equal spacers put the divider as far from the delta as from the grid.
            Spacer(minLength: StandardMetrics.dividerGap)
            Rectangle()
                .fill(Color.white.opacity(0.20))
                .frame(width: 1)
                .padding(.vertical, 8)
            Spacer(minLength: StandardMetrics.dividerGap)

            StandardGrid(slots: slots, snapshot: snapshot)
        }
    }
}

/// IOB, COB, Rec. and Basal, or the slots chosen in Settings: label over value, each
/// column as wide as its widest value, so no value shrinks.
private struct StandardGrid: View {
    let slots: [LiveActivitySlotOption]
    let snapshot: GlucoseSnapshot

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: StandardMetrics.gridColumnSpacing,
             verticalSpacing: StandardMetrics.gridRowSpacing)
        {
            GridRow {
                cell(slots[0])
                cell(slots[1])
            }
            GridRow {
                cell(slots[2])
                cell(slots[3])
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private func cell(_ option: LiveActivitySlotOption) -> some View {
        if option == .none {
            Color.clear.frame(width: 0, height: 36)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.gridLabel)
                    .font(StandardMetrics.gridLabelFont)
                    .foregroundStyle(.white.opacity(0.78))
                Text(Self.value(option, snapshot))
                    .font(StandardMetrics.gridValueFont)
                    .foregroundStyle(.white)
            }
            .lineLimit(1)
        }
    }

    /// The slot's value, Rec. without its "U", as IOB and COB go without theirs.
    private static func value(_ option: LiveActivitySlotOption, _ s: GlucoseSnapshot) -> String {
        if option == .recBolus, let v = s.recBolus {
            return SlimFormat.recBolus(v)
        }
        return slotFormattedValue(option: option, snapshot: s)
    }
}

/// "(-4)" beside the Standard card's arrow, as Slim's small value, its middle level with the BG's;
/// "-4" without the parentheses.
struct StandardDeltaText: View {
    let snapshot: GlucoseSnapshot
    var parentheses = true

    var body: some View {
        let delta = LAFormat.delta(snapshot)
        Text(parentheses ? "(\(delta))" : delta)
            .font(StandardMetrics.deltaFont)
            .foregroundStyle(.white.opacity(0.80))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + StandardMetrics.deltaRaise }
    }
}

/// The Standard card's last line, while an override or temp target is on: Slim's strip, purple
/// while an override is on. The time since the reading is under the BG (StandardTimer).
struct StandardFooter: View {
    let snapshot: GlucoseSnapshot
    /// In one color the purple would be a solid bar over its own text.
    @Environment(\.laMonochrome) private var monochrome

    static func isShown(_ s: GlucoseSnapshot) -> Bool {
        SlimAdjustments(snapshot: s).isActive
    }

    var body: some View {
        let adjustments = SlimAdjustments(snapshot: snapshot)
        HStack(spacing: 8) {
            SlimAdjustmentsView(snapshot: snapshot)
            Spacer(minLength: 0)
        }
        .font(StandardMetrics.stripFont)
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.horizontal, SlimMetrics.stripHorizontalPadding)
        .padding(.vertical, SlimMetrics.stripVerticalPadding)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: SlimMetrics.stripCornerRadius, style: .continuous)
                .fill(adjustments.overrideName != nil && !monochrome ? SlimMetrics.overrideFill : SlimMetrics.barFill)
        )
    }
}

/// The time since the reading under the Standard card's BG, ticking as Slim's large time does,
/// in minutes on the dimmed Always-On screen.
private struct StandardTimer: View {
    let snapshot: GlucoseSnapshot
    /// Past its stale date no update came in time, and the time since the reading would soon
    /// outgrow the room it was given ("00:00"), so it reads STALE instead.
    @Environment(\.laActivityStale) private var stale

    var body: some View {
        if stale {
            Text("STALE")
                .font(Font(StandardMetrics.timerUIFont as CTFont))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .trimmedToCaps(StandardMetrics.timerUIFont)
                .offset(x: StandardMetrics.timerIndent(snapshot, first: "S"))
        } else {
            SlimSlots([.timeSinceReading], snapshot, unitSpacing: SlimMetrics.unitSpacing, alignment: .leading,
                      naturalDigits: true)
                .font(Font(StandardMetrics.timerUIFont as CTFont))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .trimmedToCaps(StandardMetrics.timerUIFont)
                .offset(x: StandardMetrics.timerIndent(snapshot))
        }
    }
}

/// Whether the activity is past its stale date (`context.isStale`), set on the lock screen view.
private struct LAActivityStaleKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var laActivityStale: Bool {
        get { self[LAActivityStaleKey.self] }
        set { self[LAActivityStaleKey.self] = newValue }
    }
}

/// Whether the card is drawn in one color, as a Mac's desktop draws its widgets while another
/// app is in front: every view then turns white and keeps only how see-through it is. A solid
/// fill would cover what is on it, so each fill goes or turns faint. Set by `MacStandardCard`,
/// and by BGWidgetView for the iPhone's Home Screen widget, which the tinted and clear Home
/// Screen draw the same way.
private struct LAMonochromeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var laMonochrome: Bool {
        get { self[LAMonochromeKey.self] }
        set { self[LAMonochromeKey.self] = newValue }
    }
}

// MARK: - CarPlay and watch Smart Stack

/// CarPlay Dashboard and the watch Smart Stack, with either lock screen style, in the lock screen's
/// order: BG, arrow and the first slot, with the large slot (time since the reading) at the far
/// right, and the two small slots on a glass pill at the bottom left. The card is dark, with the
/// BG color washing in toward the bottom right and the lock screen's graph glowing across its
/// lower half, so the graph's newest end has the bottom right to itself and runs through no text.
/// The card draws its own colors, since CarPlay leaves out the activity's background tint. Plain
/// text, stacks and shapes in plain colors or gradients, with no GeometryReader, masks or
/// system-updated date ranges; the Graph setting turns the graph off.
struct SmallActivityView: View {
    let snapshot: GlucoseSnapshot
    /// As the iPhone's Home Screen widget drawn in one color (`laMonochrome`, which BGWidgetView
    /// sets), the card's solid fill would be a white slab over its own text: the card then draws
    /// no fill, and shows on the glass the system puts under the widget.
    @Environment(\.laMonochrome) private var monochrome

    var body: some View {
        let s = snapshot
        let slots = LAAppGroupSettings.slimLockScreenSlots()
        let cardColor = LAAppGroupSettings.cardColor()
        // Read once; nil while the graph is off.
        let readings = LAAppGroupSettings.carPlayGraph() ? slimGraphReadings(s) : nil

        // The largest BG that fits, up to 40 pt: room around the text rather than as much text
        // as the card holds.
        ViewThatFits {
            SmallCard(snapshot: s, slots: slots, cardColor: cardColor, sizes: SmallSizes(40))
            SmallCard(snapshot: s, slots: slots, cardColor: cardColor, sizes: SmallSizes(37))
            SmallCard(snapshot: s, slots: slots, cardColor: cardColor, sizes: SmallSizes(34))
            SmallCard(snapshot: s, slots: slots, cardColor: cardColor, sizes: SmallSizes(31))
            SmallCard(snapshot: s, slots: slots, cardColor: cardColor, sizes: SmallSizes(28))
            SmallCard(snapshot: s, slots: slots, cardColor: cardColor, sizes: SmallSizes(25))
            SmallCard(snapshot: s, slots: slots, cardColor: cardColor, sizes: SmallSizes(22))
        }
        .lineLimit(1)
        .minimumScaleFactor(SmallMetrics.minimumScale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, SmallMetrics.horizontalPadding)
        .padding(.vertical, SmallMetrics.verticalPadding)
        .background {
            ZStack {
                // Out to the edges of the system's card, past any margin it keeps.
                if !monochrome {
                    Group {
                        SmallMetrics.base
                        if cardColor {
                            Rectangle().fill(LACardColor.fullWash(for: s))
                        }
                        Rectangle().fill(SmallMetrics.sheen)
                        Rectangle().fill(SmallMetrics.gloss)
                    }
                    .padding(-SmallMetrics.bleed)
                }

                if let readings {
                    // The lower half, under the top row.
                    VStack(spacing: 0) {
                        Color.clear
                        SmallGraph(readings: readings, unit: s.unit)
                    }
                }
            }
        }
    }
}

/// The card at one size: BG, arrow and the first slot, with the large slot at the far right;
/// the small slots on a glass pill at the bottom left.
private struct SmallCard: View {
    let snapshot: GlucoseSnapshot
    let slots: [SlimSlotOption]
    let cardColor: Bool
    let sizes: SmallSizes

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                // Measured with stand-ins for the widest BG, arrow and value, so the size
                // chosen holds from reading to reading.
                ZStack(alignment: .leading) {
                    reading(widest: true)
                        .hidden()
                    reading(widest: false)
                }
                Spacer(minLength: sizes.timeGap)
                // A ticking time keeps the width of "00:00", its digits at the right.
                SlimSlots([slots[1]], snapshot, unitSpacing: SlimMetrics.unitSpacing, alignment: .trailing)
                    .font(Font(sizes.time as CTFont))
                    .foregroundStyle(.white.opacity(SmallMetrics.secondaryOpacity))
                    .trimmedToCaps(sizes.time)
            }
            adjustments
            Spacer(minLength: sizes.rowSpacing)
            pill
        }
    }

    /// The override and temp target on a glass pill under the BG, while one is on: purple while an
    /// override is on, as on the lock screen's strip.
    @ViewBuilder
    private var adjustments: some View {
        if let text = SmallMetrics.adjustmentsText(snapshot) {
            let overrideOn = SlimAdjustments(snapshot: snapshot).overrideName != nil
            Text(text)
                .font(Font(sizes.detail as CTFont))
                .foregroundStyle(.white.opacity(SlimMetrics.detailOpacity))
                .trimmedToCaps(sizes.detail)
                .padding(.horizontal, sizes.pillHorizontalPadding)
                .padding(.vertical, sizes.pillVerticalPadding)
                .background { SmallGlass(tint: overrideOn ? SlimMetrics.overrideFill : nil) }
                .padding(.top, sizes.rowSpacing)
        }
    }

    /// BG, arrow and the first slot in parentheses, their cap heights centered on each other.
    private func reading(widest: Bool) -> some View {
        let s = snapshot
        let z = sizes
        let bgColor: Color = cardColor ? .white : LACardColor.loopFollowColor(s.glucose, unit: s.unit)
        // The stand-ins are in tabular digits, as wide as any reading's.
        let glucose = widest ? Text(SmallSizes.widestGlucose(s)).monospacedDigit() : Text(LAFormat.glucose(s))
        let arrow = Text(widest ? SmallSizes.widestArrow(s) : LAFormat.trendArrow(s))
        let widestValue = widest ? SmallSizes.widestValue(slots[0], s) : nil

        return HStack(alignment: .center, spacing: z.gap) {
            glucose
                .font(Font(z.glucose as CTFont))
                .foregroundStyle(bgColor)
                .trimmedToCaps(z.glucose)

            arrow
                .font(Font(z.arrow as CTFont))
                .foregroundStyle(.white)
                .trimmedToCaps(z.arrow)

            Group {
                if let widestValue {
                    Text(widestValue).monospacedDigit()
                } else {
                    SlimSlots([slots[0]], s, unitSpacing: SlimMetrics.unitSpacing, prefix: "(", suffix: ")", alignment: .leading)
                }
            }
            .font(Font(z.value as CTFont))
            .foregroundStyle(.white.opacity(SmallMetrics.secondaryOpacity))
            .trimmedToCaps(z.value)
        }
    }

    /// The two small slots on a glass pill.
    @ViewBuilder
    private var pill: some View {
        if !(slots[2].isEmpty && slots[3].isEmpty) {
            SlimSlots([slots[2], slots[3]], snapshot, separator: SlimMetrics.detailSeparator,
                      unitSpacing: SlimMetrics.unitSpacing, alignment: .center)
                .font(Font(sizes.detail as CTFont))
                .foregroundStyle(.white.opacity(SlimMetrics.detailOpacity))
                .trimmedToCaps(sizes.detail)
                .padding(.horizontal, sizes.pillHorizontalPadding)
                .padding(.vertical, sizes.pillVerticalPadding)
                .background { SmallGlass() }
        }
    }
}

/// Sizes of the card for one BG size; the rest follow from it.
private struct SmallSizes {
    let glucose: UIFont
    let arrow: UIFont
    let value: UIFont
    let time: UIFont
    let detail: UIFont
    let gap: CGFloat
    let timeGap: CGFloat
    let rowSpacing: CGFloat
    let pillHorizontalPadding: CGFloat
    let pillVerticalPadding: CGFloat

    init(_ bg: CGFloat) {
        glucose = .systemFont(ofSize: bg, weight: .semibold)
        arrow = .systemFont(ofSize: bg * 0.68, weight: .semibold)
        value = .systemFont(ofSize: bg * 0.5, weight: .medium)
        time = .monospacedDigitSystemFont(ofSize: bg * 0.55, weight: .medium)
        let detailFont = UIFont.systemFont(ofSize: max(bg * 0.33, 11), weight: .semibold)
        detail = detailFont
        gap = bg * 0.15
        timeGap = bg * 0.3
        rowSpacing = bg * 0.2
        pillHorizontalPadding = bg * 0.22
        // Room under the baseline for the "g" of grams, clear of the pill's edge.
        pillVerticalPadding = max(bg * 0.12, 2.5 - detailFont.descender)
    }

    /// The widest BG of its unit.
    static func widestGlucose(_ s: GlucoseSnapshot) -> String {
        // Fork: LOW and HIGH take their own width.
        if let word = GlucoseDisplay.outOfRange(s.glucose) { return word }
        return s.unit == .mmol ? "00.0" : "000"
    }

    /// A double arrow as it is; any other as wide as the flat arrow, so the size holds
    /// as the trend turns.
    static func widestArrow(_ s: GlucoseSnapshot) -> String {
        let arrow = LAFormat.trendArrow(s)
        return arrow.count > 1 ? arrow : "→"
    }

    /// The widest delta of its unit, in parentheses, when the first slot is the delta.
    static func widestValue(_ slot: SlimSlotOption, _ s: GlucoseSnapshot) -> String? {
        guard slot == .metric(.delta) else { return nil }
        return s.unit == .mmol ? "(+0.0)" : "(+00)"
    }
}

/// The lock screen's graph across the lower half of the CarPlay and watch Smart Stack card: the
/// last 3 hours in LoopFollow's BG colors, thicker and brighter toward now, with a glow around the
/// line, a fill that fades down, dotted guides and a dot on the newest reading. The older part
/// fades out to the left, under the pill, as on the watch complication.
private struct SmallGraph: View {
    let readings: [LARecentReadings.Reading]
    let unit: GlucoseSnapshot.Unit
    /// In one color (`laMonochrome`) the fill and the glow are as white as the line over them:
    /// they are drawn fainter, so the line stands out.
    @Environment(\.laMonochrome) private var monochrome

    private static let window: TimeInterval = 3 * 3600

    var body: some View {
        let shown = Self.recent(readings)
        let plot = Self.plot(shown)
        if plot.points.count >= 2 {
            let colors = shown.map { LACardColor.loopFollowColor($0.mgdl, unit: unit) }
            let newest = colors[colors.count - 1]
            let points = plot.points
            // The fill and the glow at their full strength, or fainter in one color.
            let soft: Double = monochrome ? SmallMetrics.monochromeFill : 1
            ZStack {
                SmallGuidesShape(low: graphValue(plot.low, unit), high: graphValue(plot.high, unit), unit: unit)
                    .stroke(SmallMetrics.guideColor, style: StrokeStyle(lineWidth: 0.5, dash: [1, 3]))

                // One curve, its colors and strength changing smoothly along it, so nothing overlaps
                // itself: a faint fill, stronger just under the line; the glow over the newer part;
                // a thin line all along; and a bold line coming in toward now. Shapes and gradients
                // only, which CarPlay draws.
                ZStack {
                    SmallCurveShape(points: points, part: .area)
                        .fill(Self.along(points, colors) { 0.16 * soft * Self.fade($0) })
                    SmallCurveShape(points: points, part: .band(SmallMetrics.fillBand))
                        .fill(Self.along(points, colors) { 0.2 * soft * Self.fade($0) })
                    SmallCurveShape(points: points, part: .line)
                        .stroke(Self.along(points, colors) { SmallMetrics.glowOpacity * soft * Self.fade($0) },
                                style: StrokeStyle(lineWidth: SmallMetrics.glowLineWidth, lineCap: .round, lineJoin: .round))
                    SmallCurveShape(points: points, part: .line)
                        .stroke(Self.along(points, colors) { 0.15 + 0.85 * Self.fade($0) },
                                style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                    SmallCurveShape(points: points, part: .line)
                        .stroke(Self.along(points, colors) { min(max(($0 - 0.15) / 0.6, 0), 1) },
                                style: StrokeStyle(lineWidth: SmallMetrics.boldLineWidth, lineCap: .round, lineJoin: .round))

                    // The newest reading: a halo, the dot and a bright center.
                    SmallDotShape(points: points, radius: SmallMetrics.haloRadius)
                        .fill(newest.opacity(0.3))
                    SmallDotShape(points: points, radius: SmallMetrics.dotRadius)
                        .fill(newest)
                    SmallDotShape(points: points, radius: SmallMetrics.dotCenterRadius)
                        .fill(Color.white)
                }
                // Room at the right for the whole newest dot. The curve's frame is then exactly as
                // wide as the plot, so each reading's color sits on the gradient where it is drawn.
                .padding(.trailing, SmallMetrics.haloRadius + 3.5)
            }
        }
    }

    /// The older part fades out, toward the pill at the left.
    private static func fade(_ t: Double) -> Double {
        min(max((t - 0.2) / 0.5, 0), 1)
    }

    /// Left to right through each reading's color, at its place across the graph, at the strength
    /// `strength` gives for its place from the oldest (0) to the newest (1).
    private static func along(_ points: [CGPoint], _ colors: [Color], strength: (Double) -> Double) -> LinearGradient {
        let n = min(points.count, colors.count)
        let stops: [Gradient.Stop] = (0 ..< n).map { i in
            let t = Double(i) / Double(max(n - 1, 1))
            return .init(color: colors[i].opacity(strength(t)), location: min(max(points[i].x, 0), 1))
        }
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }

    /// The readings in the last 3 hours, oldest first.
    private static func recent(_ readings: [LARecentReadings.Reading]) -> [LARecentReadings.Reading] {
        guard let newest = readings.last?.date else { return [] }
        return readings.filter { $0.date >= newest - window }
    }

    /// Each reading from 0 to 1 across, oldest to newest, and down, highest to lowest, over
    /// the BG range padded by 2 mg/dL (`low` and `high`). Under 3 hours of history still fills
    /// the width.
    private static func plot(_ shown: [LARecentReadings.Reading]) -> (points: [CGPoint], low: Double, high: Double) {
        guard let first = shown.first, let last = shown.last else { return ([], 0, 0) }
        let values = shown.map(\.mgdl)
        let lo = (values.min() ?? 40) - 2
        let hi = (values.max() ?? 300) + 2
        let span = last.date - first.date
        let points = shown.map { reading in
            CGPoint(x: span > 0 ? (reading.date - first.date) / span : 1,
                    y: hi > lo ? (hi - reading.mgdl) / (hi - lo) : 0.5)
        }
        return (points, lo, hi)
    }
}

/// The graph's curve through all its points, given from 0 to 1 across and down, in the frame the
/// shape is given: the line, the area under it down to the bottom, or a band of `depth` under it.
private struct SmallCurveShape: Shape {
    enum Part {
        case line
        case area
        case band(CGFloat)
    }

    let points: [CGPoint]
    let part: Part

    func path(in rect: CGRect) -> Path {
        var path = Path()
        // Nothing to draw into an empty or unbounded frame.
        guard let plot = SmallPlotArea(rect) else { return path }
        let p = points.map(plot.point)
        guard p.count >= 2 else { return path }
        path.move(to: p[0])
        for i in 0 ..< p.count - 1 {
            let (c1, c2) = catmullRomControls(p, i)
            path.addCurve(to: p[i + 1], control1: c1, control2: c2)
        }
        switch part {
        case .line:
            break
        case .area:
            path.addLine(to: CGPoint(x: p[p.count - 1].x, y: rect.maxY))
            path.addLine(to: CGPoint(x: p[0].x, y: rect.maxY))
            path.closeSubpath()
        case let .band(depth):
            // Back along the same curve, lowered by `depth`.
            let down = CGAffineTransform(translationX: 0, y: depth)
            path.addLine(to: p[p.count - 1].applying(down))
            for i in stride(from: p.count - 2, through: 0, by: -1) {
                let (c1, c2) = catmullRomControls(p, i)
                path.addCurve(to: p[i].applying(down), control1: c2.applying(down), control2: c1.applying(down))
            }
            path.closeSubpath()
        }
        return path
    }
}

/// A circle of `radius` on the newest point of the graph, in the frame its shapes are given.
private struct SmallDotShape: Shape {
    let points: [CGPoint]
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let plot = SmallPlotArea(rect), let last = points.last else { return Path() }
        let center = plot.point(last)
        return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    }
}

/// Dotted lines across the graph at round BG values, as on the lock screen graph: the smallest
/// step that leaves them at least `SlimMetrics.graphGuideSpacing` apart.
private struct SmallGuidesShape: Shape {
    /// The BG at the bottom and the top of the plot, in the graph's unit.
    let low: Double
    let high: Double
    let unit: GlucoseSnapshot.Unit

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard high > low, let plot = SmallPlotArea(rect) else { return path }
        let steps: [Double] = unit == .mmol ? [0.5, 1, 2, 5, 10] : [5, 10, 20, 25, 50, 100]
        guard let step = steps.first(where: { plot.height * CGFloat($0 / (high - low)) >= SlimMetrics.graphGuideSpacing })
        else { return path }
        for value in stride(from: (low / step).rounded(.up) * step, through: high, by: step) {
            let y = plot.point(CGPoint(x: 0, y: (high - value) / (high - low))).y
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

/// Where the graph's points go in the frame its shapes are given: room above for the glow, and
/// below so the line clears the card's rounded corner. The curve's frame leaves room at the right
/// for the newest dot. Nil for an empty or unbounded frame.
private struct SmallPlotArea {
    private static let top: CGFloat = 4
    private static let bottom: CGFloat = 9

    let rect: CGRect
    var height: CGFloat {
        rect.height - Self.top - Self.bottom
    }

    init?(_ rect: CGRect) {
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0,
              rect.height > Self.top + Self.bottom
        else {
            return nil
        }
        self.rect = rect
    }

    /// A point given from 0 to 1 across and down.
    func point(_ normalized: CGPoint) -> CGPoint {
        CGPoint(x: rect.minX + normalized.x * rect.width,
                y: rect.minY + Self.top + normalized.y * height)
    }
}

/// Margins and colors of the CarPlay and watch Smart Stack card.
private enum SmallMetrics {
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 10
    /// How far the smallest size may still shrink where even it does not fit.
    static let minimumScale: CGFloat = 0.8
    /// Under everything: a deep frosted gray rather than black, which stood out on CarPlay's light
    /// dashboard. CarPlay draws the activity on its own gray, whatever tint it sets.
    static let base = Color(red: 0.243, green: 0.243, blue: 0.267)
    /// Light from above across the card, as on glass.
    static let sheen = LinearGradient(stops: [.init(color: .white.opacity(0.26), location: 0),
                                              .init(color: .white.opacity(0.08), location: 0.25),
                                              .init(color: .white.opacity(0), location: 0.5)],
                                      startPoint: .top, endPoint: .bottom)
    /// A soft reflection across the upper left, as on a glass face.
    static let gloss = LinearGradient(stops: [.init(color: .white.opacity(0), location: 0.18),
                                              .init(color: .white.opacity(0.12), location: 0.3),
                                              .init(color: .white.opacity(0), location: 0.42)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
    /// How far the card's colors reach past the view, to the edges of the system's card.
    static let bleed: CGFloat = 24
    /// The delta and the time beside the BG.
    static let secondaryOpacity: Double = 0.9
    static let guideColor = Color.white.opacity(0.12)
    /// The graph's lines: the bold one toward now, and the glow under them, this faint.
    static let boldLineWidth: CGFloat = 2.8
    static let glowLineWidth: CGFloat = 7.5
    static let glowOpacity: Double = 0.2
    /// How deep under the line its fill is stronger.
    static let fillBand: CGFloat = 10
    /// How much of the graph's fill and glow is left in one color (`laMonochrome`): what the
    /// lock screen graph's fill keeps on a Mac.
    static let monochromeFill: Double = 0.35
    /// The dot on the newest reading.
    static let haloRadius: CGFloat = 6.5
    static let dotRadius: CGFloat = 3.4
    static let dotCenterRadius: CGFloat = 1.5
    /// The pill under the small slots, made to look like glass: a light frosted fill and a
    /// brighter hairline edge. Plain colors, since a real glass effect needs a live blur.
    static let glassFill = Color.white.opacity(0.14)
    static let glassEdge = Color.white.opacity(0.3)
    static let glassEdgeWidth: CGFloat = 0.75
    /// Light across the top of a pill, as on the card.
    static let glassShine = LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0)],
                                           startPoint: .top, endPoint: .center)

    /// The override and temp target, for their pill under the BG: "Exercise · ends 1:30". Their ends
    /// are times rather than countdowns, which stay right between the activity's updates without
    /// a ticking timer. Nil while neither is on.
    static func adjustmentsText(_ s: GlucoseSnapshot) -> String? {
        let a = SlimAdjustments(snapshot: s)
        var parts: [String] = []
        if let name = a.overrideName { parts.append(name + ends(a.overrideEnd)) }
        if let target = a.tempTargetText { parts.append("TT \(target)" + ends(a.tempTargetEnd)) }
        return parts.isEmpty ? nil : parts.joined(separator: SlimMetrics.detailSeparator)
    }

    /// " · ends 1:30" for an end within two hours, as the other cards count down only then.
    private static func ends(_ end: Date?) -> String {
        guard let end, end.timeIntervalSinceNow <= SlimAdjustments.countdownMaxRemaining else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = LAAppGroupSettings.slimClock24h() ? "HH:mm" : "h:mm"
        return SlimMetrics.detailSeparator + "ends " + formatter.string(from: end)
    }
}

/// The glass under the CarPlay card's pills: a light frosted fill, or `tint`, a shine across the top
/// and a brighter hairline edge. Plain colors, since a real glass effect needs a live blur.
private struct SmallGlass: View {
    var tint: Color?
    /// In one color (`laMonochrome`) a tint would be a near solid pill over its own text, and
    /// the shine only thickens the fill: the pill keeps its faint fill and its edge.
    @Environment(\.laMonochrome) private var monochrome

    var body: some View {
        ZStack {
            Capsule().fill(monochrome ? SmallMetrics.glassFill : (tint ?? SmallMetrics.glassFill))
            if !monochrome {
                Capsule().fill(SmallMetrics.glassShine)
            }
            Capsule().strokeBorder(SmallMetrics.glassEdge, lineWidth: SmallMetrics.glassEdgeWidth)
        }
    }
}

private extension View {
    /// Leaves out the blank space above the cap height and below the baseline, so
    /// the text is only as tall as its digits.
    func trimmedToCaps(_ font: UIFont) -> some View {
        padding(.top, font.capHeight - font.ascender)
            .padding(.bottom, font.descender)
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

    /// The BG color washing in toward the bottom right of the CarPlay and watch Smart Stack
    /// card, stronger the further BG is outside the range.
    static func wash(for snapshot: GlucoseSnapshot) -> LinearGradient {
        let color = loopFollowColor(snapshot.glucose, unit: snapshot.unit)
        let strength = min(opacity(for: snapshot) + 0.1, 0.9)
        return LinearGradient(stops: [.init(color: color.opacity(0), location: 0.25),
                                      .init(color: color.opacity(strength), location: 1)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// The CarPlay and Smart Stack card's wash: the BG color across the whole card, lighter at the
    /// top left and fullest at the bottom right, so no part of the card is the plain gray under it.
    static func fullWash(for snapshot: GlucoseSnapshot) -> LinearGradient {
        let color = loopFollowColor(snapshot.glucose, unit: snapshot.unit)
        let strength = min(opacity(for: snapshot) + 0.1, 0.9)
        return LinearGradient(colors: [color.opacity(strength * 0.36), color.opacity(strength)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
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

// MARK: - Mac BG widget

/// Fork: the Standard lock screen card (LockScreenLiveActivityView) as the Mac's BG widget, from the
/// reading and the meal reminder the iPhone's card counts down: BG, arrow and delta, the time since
/// the reading with the meal countdown beside it, the grid, the graph, the CGM state, the override
/// and temp target strip, and Not Looping. A widget has no activity background tint, so the card
/// draws its own, as the CarPlay and Smart Stack card does.
///
/// While another app is in front, and always with the monochrome widget style, the desktop draws
/// its widgets in one color on its own glass: every view turns white and keeps only how
/// see-through it is. The card's solid fill would then be a white slab over all of it, so in
/// that mode the card draws no fill of its own and its parts go without theirs
/// (`laMonochrome`); the text and the graph show on the desktop's glass, as Apple's widgets do.
struct MacStandardCard: View {
    let snapshot: GlucoseSnapshot
    let meal: MealCountdown?

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let monochrome = renderingMode != .fullColor
        card
            // In one color Not Looping has no red to cover the card with, so the card makes way for it.
            .opacity(monochrome && snapshot.isNotLooping ? 0 : 1)
            .background {
                if !monochrome { cardFill }
            }
            .overlay {
                if !monochrome {
                    ContainerRelativeShape().stroke(Color.white.opacity(0.20), lineWidth: 1)
                }
            }
            .overlay {
                if snapshot.isNotLooping { notLooping(filled: !monochrome) }
            }
            .environment(\.laMonochrome, monochrome)
    }

    /// The card's rows, as on the lock screen.
    private var card: some View {
        let s = snapshot
        return VStack(spacing: 6) {
            StandardTopRow(snapshot: s, slots: LAAppGroupSettings.slots(), meal: s.isNotLooping ? nil : meal)

            StandardGraphRow(snapshot: s, onMac: true)

            if let sensorState = s.cgmSensorState {
                Text("CGM: \(sensorState)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            if StandardFooter.isShown(s) {
                StandardFooter(snapshot: s)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 14)
        .padding(.top, StandardMetrics.macTopPadding)
        .padding(.bottom, 8)
    }

    /// The card's own colors, in place of an activity's background tint.
    private var cardFill: some View {
        Group {
            SmallMetrics.base
            if LAAppGroupSettings.cardColor() {
                Rectangle().fill(LACardColor.fullWash(for: snapshot))
            }
            Rectangle().fill(SmallMetrics.sheen)
            Rectangle().fill(SmallMetrics.gloss)
        }
        .padding(-SmallMetrics.bleed)
    }

    /// Not Looping over the card: on red, or alone where the card is drawn in one color.
    private func notLooping(filled: Bool) -> some View {
        ZStack {
            if filled {
                ContainerRelativeShape()
                    .fill(Color(uiColor: UIColor.systemRed).opacity(0.85))
            }

            VStack(spacing: 4) {
                Text("Not Looping")
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundStyle(.white)
                    .tracking(1.5)

                if let sensorState = snapshot.cgmSensorState {
                    Text("CGM: \(sensorState)")
                        .font(.system(size: 14, weight: .semibold))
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
