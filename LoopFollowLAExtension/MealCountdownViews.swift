// LoopFollow
// MealCountdownViews.swift

// Fork-only: the meal reminder's countdown on the Standard Live Activity card (beside the time
// since the reading) and in the Dynamic Island (its right side). SlimLiveActivity.swift places them.

import SwiftUI
import WidgetKit

enum MealCountdownLA {
    #if !targetEnvironment(macCatalyst) // Fork: the Live Activity's state is not on a Mac
    /// The countdown the BG card and the Dynamic Island show. Only in the Standard style, whose
    /// card counts the reminder down in place of AlarmKit's own card (`MealCountdown.onBGCard`);
    /// the Slim style keeps that card and is left as it is. Not while Not Looping shows.
    static func shown(_ state: GlucoseLiveActivityAttributes.ContentState) -> MealCountdown? {
        guard LAAppGroupSettings.style().usesStandardCard, !state.snapshot.isNotLooping else { return nil }
        return MealCountdown.shown(state.meal)
    }
    #endif

    /// iOS's orange on a dark background.
    static let orange = Color(red: 1, green: 0.624, blue: 0.039)
    /// The counting pill's digits: a lighter orange, easier to read on the dark fill.
    static let lightOrange = Color(red: 1, green: 0.702, blue: 0.251)
    /// The counting pill's fill: a dark amber, so its outline and digits stand out on any card color.
    static let pillFill = Color(red: 0.165, green: 0.133, blue: 0.027)
}

/// "13:45" counting down to `due`, laid out at the width of its widest ("00:00", or "0:00:00"
/// past an hour), since a ticking timer otherwise takes all the free width in its row. On the
/// dimmed Always-On screen "14m", which iOS keeps current there.
struct MealCountdownTimer: View {
    let due: Date
    var alignment: Alignment = .trailing

    @Environment(\.isLuminanceReduced) private var reduced

    var body: some View {
        let now = Date()
        let end = max(now, due)
        let hours = end.timeIntervalSince(now) >= 3600
        let template = reduced ? (hours ? "0h 00m" : "00m") : (hours ? "0:00:00" : "00:00")
        Text(template)
            .hidden()
            .overlay(alignment: alignment) {
                Group {
                    if reduced {
                        Text(TimeDataSource<Range<Date>>.dateRange(endingAt: end),
                             format: .components(style: .narrow, fields: [.hour, .minute]))
                    } else {
                        Text(timerInterval: now ... end, countsDown: true)
                    }
                }
                .multilineTextAlignment(alignment.horizontal == .leading ? .leading
                    : alignment.horizontal == .trailing ? .trailing : .center)
            }
            .monospacedDigit()
    }
}

/// The Standard card's pill beside the time since the reading: dark with an orange outline and
/// the countdown while it counts; solid orange with "Eat now" once it rings.
struct MealCountdownPill: View {
    /// How much of the pill fits beside the time: all of it, without the icon, or smaller.
    enum Fit {
        case full, noIcon, small

        var icon: Bool { self == .full }
        var fontSize: CGFloat { self == .small ? 15 : 17 }
    }

    let meal: MealCountdown
    var fit: Fit = .full
    /// On a Mac's desktop drawn in one color (`laMonochrome`) a filled pill would cover its own
    /// text: it keeps its outline and goes without the fill.
    @Environment(\.laMonochrome) private var monochrome

    var body: some View {
        let due = meal.phase() == .due
        HStack(spacing: 4) {
            if fit.icon {
                Image(systemName: "fork.knife")
                    .font(.system(size: fit.fontSize * 0.8, weight: .semibold))
            }
            if due {
                Text("Eat now")
            } else {
                MealCountdownTimer(due: meal.dueAt, alignment: .center)
            }
        }
        .font(.system(size: fit.fontSize, weight: due ? .bold : .semibold))
        .foregroundStyle(due && !monochrome ? Color.black : MealCountdownLA.lightOrange)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background {
            if !monochrome {
                Capsule().fill(due ? MealCountdownLA.orange : MealCountdownLA.pillFill)
            }
        }
        .overlay {
            if !due || monochrome {
                Capsule().strokeBorder(MealCountdownLA.orange, lineWidth: 1.5)
            }
        }
    }
}

/// The Dynamic Island's right side while a meal reminder shows: the fork and knife and the
/// countdown in orange, or "Eat now" once it rings.
struct MealCountdownIsland: View {
    let meal: MealCountdown
    let font: Font

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "fork.knife")
            if meal.phase() == .due {
                Text("Eat now")
            } else {
                MealCountdownTimer(due: meal.dueAt)
            }
        }
        .font(font)
        .foregroundStyle(MealCountdownLA.orange)
        .lineLimit(1)
    }
}
