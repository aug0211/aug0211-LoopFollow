// LoopFollow
// BGTimelineProvider.swift

import SwiftUI
import WidgetKit

struct BGEntry: TimelineEntry {
    let date: Date
    let data: WidgetData?
    /// The reference "now" for staleness calculation. Each entry in the batch
    /// carries the *display time* so the staleness text is correct without a reload.
    let displayDate: Date
}

struct BGTimelineProvider: TimelineProvider {
    // MARK: - Required protocol

    func placeholder(in _: Context) -> BGEntry {
        BGEntry(date: .now, data: nil, displayDate: .now)
    }

    func getSnapshot(in _: Context, completion: @escaping (BGEntry) -> Void) {
        let entry = BGEntry(date: .now, data: WidgetData.load(), displayDate: .now)
        completion(entry)
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<BGEntry>) -> Void) {
        ComplicationDiagnostics.update { state in
            state.timelineAt = Date()
            state.timelines += 1
        }
        // Try to fetch fresh BG directly from Nightscout. This runs inside
        // the widget extension process — independent of the watch app and its
        // background task budget. It runs on the timeline's own reloads and,
        // with LF Hub, on the hub's WidgetKit push for each new reading.
        WidgetNightscoutFetcher.fetch { result in
            let data: WidgetData?
            switch result {
            case let .updated(d): data = d
            case let .unchanged(d): data = d
            case let .failed(d): data = d
            }

            let now = Date()

            // Generate entries every minute for the next hour.
            // Each entry carries a different `displayDate` so the staleness text
            // advances correctly without burning a reload.
            var entries: [BGEntry] = []
            for i in 0 ..< 60 {
                let entryDate = now.addingTimeInterval(Double(i) * 60)
                entries.append(BGEntry(date: entryDate, data: data, displayDate: entryDate))
            }

            // Ask for a fresh timeline just after the next reading is due. While LF Hub pushes
            // each new reading, later: then this reload is the fallback for a push not delivered.
            let reload = ComplicationRefresh.reloadDate(after: data?.bgTimestamp, now: now,
                                                        hubPushes: ComplicationRefresh.hubPushes)
            ComplicationRefresh.shownReading = data?.bgTimestamp
            let timeline = Timeline(entries: entries, policy: .after(reload))
            completion(timeline)
        }
    }
}
