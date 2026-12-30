// LoopFollow
// LoopFollowWidgets.swift

import SwiftUI
import WidgetKit

struct BGComplicationEntryView: View {
    let entry: BGEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            CircularComplicationView(entry: entry)
        case .accessoryRectangular:
            RectangularComplicationView(entry: entry)
        default:
            RectangularComplicationView(entry: entry)
        }
    }
}

struct BGComplicationWidget: Widget {
    let kind: String = "BGComplication"

    var body: some WidgetConfiguration {
        let configuration = StaticConfiguration(kind: kind, provider: BGTimelineProvider()) { entry in
            BGComplicationEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "loopfollow://open"))
        }
        .configurationDisplayName("BG Monitor")
        .description("Blood glucose with trend and stats.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
        // watchOS 26: LF Hub can push the complication a reload on each new reading.
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        if #available(iOS 26.0, watchOS 26.0, *) {
            ComplicationDiagnostics.update { state in
                state.pushSetUpAt = Date()
                state.system = system
            }
            return configuration.pushHandler(BGWidgetPushHandler.self)
        }
        ComplicationDiagnostics.update { $0.system = system }
        return configuration
    }
}

@main
struct LoopFollowWidgetBundle: WidgetBundle {
    var body: some Widget {
        BGComplicationWidget()
        BolusShortcutWidget()
        MealShortcutWidget()
        OverrideShortcutWidget()
        TempTargetShortcutWidget()
        PagerShortcutWidget() // Fork: opens Pager
        PagerPersonWidgets().body // Fork: opens Pager on one person, one complication for each button
        #if os(iOS)
            BGLiveActivityWidget()
        #endif
    }
}
