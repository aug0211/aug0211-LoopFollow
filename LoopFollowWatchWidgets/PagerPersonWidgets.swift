// LoopFollow
// PagerPersonWidgets.swift

import SwiftUI
import WidgetKit

// Fork: a Pager complication for each of the watch's Pager buttons, a person or Everyone: a round
// one in that button's color, with its name. A tap opens LoopFollow on Pager with that button
// showing, ready to page them.
//
// Each is a plain complication of its own, for the first, second, ... button in the iPhone's
// order, as the Bolus and Meal ones are. A single complication that took the person as a setting
// (AppIntentConfiguration with a recommendation for each button) made the watch offer none of
// LoopFollow's complications at all, the BG one included, so that way is not used.

/// One of the Pager buttons by its place in the iPhone's order.
enum PagerPersonSlot {
    /// As many as get a complication; the buttons after these have none.
    static let count = 6

    static func kind(_ index: Int) -> String { "PagerPerson\(index + 1)" }

    static var kinds: [String] { (0 ..< count).map(kind) }

    static func button(_ index: Int) -> PagerButton? {
        let buttons = PagerAppGroup.settings.buttons
        return buttons.indices.contains(index) ? buttons[index] : nil
    }

    /// The button's name without the space around it.
    static func name(_ button: PagerButton) -> String {
        let name = button.label.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Pager" : name
    }

    /// What fits in the circle: the first word, and of a long one its first four letters.
    static func short(_ button: PagerButton) -> String {
        if button.pagesEveryone { return "ALL" }
        let word = name(button).split(separator: " ").first.map(String.init) ?? name(button)
        return String(word.prefix(4)).uppercased()
    }

    /// The name the watch face's list shows: whom it pages now, or which button it waits for.
    static func title(_ index: Int) -> String {
        button(index).map { "Page \(name($0))" } ?? "Pager button \(index + 1)"
    }

    /// loopfollow://pager?to=<the button's target>
    static func link(_ target: String) -> URL? {
        var components = URLComponents()
        components.scheme = "loopfollow"
        components.host = "pager"
        components.queryItems = [URLQueryItem(name: "to", value: target)]
        return components.url
    }
}

struct PagerPersonView: View {
    let index: Int
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if let button = PagerPersonSlot.button(index) {
            person(button)
                .widgetURL(PagerPersonSlot.link(button.target))
        } else {
            // No button in this place: the plain Pager complication, opening Pager.
            ActionShortcutView(systemImage: "antenna.radiowaves.left.and.right", color: .yellow)
                .widgetURL(URL(string: "loopfollow://pager"))
        }
    }

    /// In full color a disc of the button's color with its name in black or white, whichever
    /// reads on it. On a face that draws complications in one tint, the name on the face's own
    /// round background, since a filled disc would be a blank circle there.
    @ViewBuilder
    private func person(_ button: PagerButton) -> some View {
        let fullColor = renderingMode == .fullColor
        let ink: Color = fullColor ? (PagerColors.isLight(button.color) ? .black : .white) : .primary
        ZStack {
            if fullColor {
                Circle().fill(Color(pagerHex: button.color))
            } else {
                AccessoryWidgetBackground()
            }
            VStack(spacing: 0) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .bold))
                Text(PagerPersonSlot.short(button))
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .foregroundColor(ink)
            .padding(.horizontal, 5)
            .widgetAccentable()
        }
        .accessibilityLabel(Text("Page \(PagerPersonSlot.name(button))"))
    }
}

/// The complication for the button in one place. Each place is a widget type of its own below,
/// since a widget is made without arguments.
protocol PagerPersonSlotWidget: Widget {
    static var index: Int { get }
}

extension PagerPersonSlotWidget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: PagerPersonSlot.kind(Self.index), provider: ActionTimelineProvider()) { _ in
            PagerPersonView(index: Self.index)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(PagerPersonSlot.title(Self.index))
        .description("Opens Pager on this person, ready to page them.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct PagerPerson1Widget: PagerPersonSlotWidget { static let index = 0 }
struct PagerPerson2Widget: PagerPersonSlotWidget { static let index = 1 }
struct PagerPerson3Widget: PagerPersonSlotWidget { static let index = 2 }
struct PagerPerson4Widget: PagerPersonSlotWidget { static let index = 3 }
struct PagerPerson5Widget: PagerPersonSlotWidget { static let index = 4 }
struct PagerPerson6Widget: PagerPersonSlotWidget { static let index = 5 }

/// The six of them as one entry in LoopFollow's bundle.
struct PagerPersonWidgets: WidgetBundle {
    var body: some Widget {
        PagerPerson1Widget()
        PagerPerson2Widget()
        PagerPerson3Widget()
        PagerPerson4Widget()
        PagerPerson5Widget()
        PagerPerson6Widget()
    }
}
