// LoopFollow
// PagerShortcutWidget.swift

import SwiftUI
import WidgetKit

/// Fork: the Pager complication, a round button on the watch face that opens LoopFollow on Pager, on
/// the person who paged last, ready to tap to page or hold to talk.
struct PagerShortcutWidget: Widget {
    let kind = "PagerShortcut"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ActionTimelineProvider()) { _ in
            ActionShortcutView(systemImage: "antenna.radiowaves.left.and.right", color: .yellow)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "loopfollow://pager"))
        }
        .configurationDisplayName("Pager")
        .description("Opens Pager: tap to page, hold to talk.")
        .supportedFamilies([.accessoryCircular])
    }
}
