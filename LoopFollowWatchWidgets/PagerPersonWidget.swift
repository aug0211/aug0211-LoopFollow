// LoopFollow
// PagerPersonWidget.swift

import AppIntents
import SwiftUI
import WidgetKit

// Fork: a Pager complication for each of the watch's Pager buttons, a person or Everyone: a round
// one in that button's color, with its name. A tap opens LoopFollow on Pager with that button
// showing, ready to page them. The watch face's list of complications offers one for each button
// (the recommendations below), and they follow the buttons as the iPhone changes them.

/// Which Pager button a complication is for, by whom it pages.
struct PagerPersonIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Pager Person"
    static var description = IntentDescription("Opens Pager on one person, ready to page them.")

    /// `PagerButton.target`: a person's id on LF Hub, or Everyone.
    @Parameter(title: "Person")
    var target: String?

    init() {}

    init(target: String) {
        self.target = target
    }
}

struct PagerPersonEntry: TimelineEntry {
    let date: Date
    /// The button it is for; nil once the iPhone has taken that button off Pager.
    let button: PagerButton?
}

struct PagerPersonProvider: AppIntentTimelineProvider {
    private func entry(for configuration: PagerPersonIntent) -> PagerPersonEntry {
        let buttons = PagerAppGroup.settings.buttons
        let button = configuration.target.flatMap { target in buttons.first { $0.target == target } }
        return PagerPersonEntry(date: .now, button: button)
    }

    func placeholder(in _: Context) -> PagerPersonEntry {
        PagerPersonEntry(date: .now, button: PagerAppGroup.settings.buttons.first)
    }

    func snapshot(for configuration: PagerPersonIntent, in _: Context) async -> PagerPersonEntry {
        entry(for: configuration)
    }

    /// Never out of date by the clock: the watch app reloads it when the buttons change.
    func timeline(for configuration: PagerPersonIntent, in _: Context) async -> Timeline<PagerPersonEntry> {
        Timeline(entries: [entry(for: configuration)], policy: .never)
    }

    /// One complication to pick for each Pager button.
    func recommendations() -> [AppIntentRecommendation<PagerPersonIntent>] {
        PagerAppGroup.settings.buttons.map { button in
            AppIntentRecommendation(intent: PagerPersonIntent(target: button.target), description: "Page \(PagerPersonView.name(button))")
        }
    }
}

struct PagerPersonView: View {
    let entry: PagerPersonEntry
    @Environment(\.widgetRenderingMode) private var renderingMode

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

    var body: some View {
        if let button = entry.button {
            person(button)
                .widgetURL(PagerPersonView.link(button.target))
        } else {
            // Its button is gone from Pager: the plain Pager complication, opening Pager.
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
                Text(PagerPersonView.short(button))
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .foregroundColor(ink)
            .padding(.horizontal, 5)
            .widgetAccentable()
        }
        .accessibilityLabel(Text("Page \(PagerPersonView.name(button))"))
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

struct PagerPersonWidget: Widget {
    static let kind = "PagerPerson"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: PagerPersonWidget.kind, intent: PagerPersonIntent.self, provider: PagerPersonProvider()) { entry in
            PagerPersonView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Pager Person")
        .description("Opens Pager on one person, ready to page them.")
        .supportedFamilies([.accessoryCircular])
    }
}
