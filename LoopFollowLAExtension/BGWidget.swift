// LoopFollow
// BGWidget.swift

// Fork: LoopFollow's BG as a widget: on the iPhone's Home Screen, Lock Screen and StandBy, and on a
// Mac from the Mac app itself, so a click opens LoopFollow there rather than iPhone Mirroring. It
// shows the reading the app keeps in the App Group, as the Live Activity's CarPlay and Smart Stack
// card does.

import SwiftUI
import WidgetKit

/// Fork: the reading the app last kept, as GlucoseSnapshotStore writes it.
enum BGWidgetSnapshot {
    /// The widget's kind; the app asks WidgetKit to reload it by this (BGWidgetReload).
    static let kind = "LoopFollowBG"

    /// GlucoseSnapshotStore's file in the App Group.
    private static let fileName = "glucose_snapshot.json"

    /// A reading this old shows dimmed: nothing newer has come since.
    static let oldAfter: TimeInterval = 15 * 60

    /// The sizes offered: on a Mac, the desktop's; on the iPhone, the Lock Screen's too.
    static var families: [WidgetFamily] {
        #if targetEnvironment(macCatalyst)
            [.systemSmall, .systemMedium]
        #else
            [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline]
        #endif
    }

    static func load() -> GlucoseSnapshot? {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroupID.current()),
            let data = try? Data(contentsOf: container.appendingPathComponent(fileName, isDirectory: false))
        else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GlucoseSnapshot.self, from: data)
    }
}

struct BGWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: GlucoseSnapshot?

    /// The reading is old at this entry's time.
    var isOld: Bool {
        guard let snapshot else { return false }
        return date.timeIntervalSince(snapshot.updatedAt) >= BGWidgetSnapshot.oldAfter
    }
}

/// Fork: the app asks for a reload with each reading it keeps; the widget also reads the file
/// again every five minutes, and dims itself once the reading is old.
struct BGWidgetProvider: TimelineProvider {
    func placeholder(in _: Context) -> BGWidgetEntry {
        BGWidgetEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in _: Context, completion: @escaping (BGWidgetEntry) -> Void) {
        completion(BGWidgetEntry(date: Date(), snapshot: BGWidgetSnapshot.load()))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<BGWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = BGWidgetSnapshot.load()
        var entries = [BGWidgetEntry(date: now, snapshot: snapshot)]
        if let snapshot {
            let old = snapshot.updatedAt.addingTimeInterval(BGWidgetSnapshot.oldAfter)
            if old > now { entries.append(BGWidgetEntry(date: old, snapshot: snapshot)) }
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(5 * 60))))
    }
}

#if !targetEnvironment(macCatalyst)
struct BGWidgetView: View {
    let entry: BGWidgetEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let s = entry.snapshot {
            switch family {
            case .accessoryInline:
                Text("\(LAFormat.glucose(s)) \(LAFormat.trendArrow(s)) \(LAFormat.delta(s))")
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Text(LAFormat.glucose(s))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .minimumScaleFactor(0.6)
                        Text(LAFormat.trendArrow(s))
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .lineLimit(1)
                }
                .opacity(entry.isOld ? 0.5 : 1)
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(LAFormat.glucose(s))
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                        Text(LAFormat.trendArrow(s))
                            .font(.system(size: 18, weight: .semibold))
                        Text(LAFormat.delta(s))
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                    }
                    Text(s.updatedAt, style: .relative)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(entry.isOld ? 0.5 : 1)
            default:
                SmallActivityView(snapshot: s)
                    .opacity(entry.isOld ? 0.55 : 1)
            }
        } else {
            Text("Open LoopFollow to show BG here")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(8)
        }
    }
}
#else
/// Fork: the BG widget on a Mac, from the reading alone: the Live Activity's views are not there.
struct BGWidgetView: View {
    let entry: BGWidgetEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let s = entry.snapshot {
            VStack(spacing: family == .systemSmall ? 2 : 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(MacBGFormat.glucose(s))
                        .font(.system(size: family == .systemSmall ? 44 : 52, weight: .bold, design: .rounded))
                        .foregroundStyle(MacBGFormat.color(s))
                    Text(MacBGFormat.trendArrow(s))
                        .font(.system(size: family == .systemSmall ? 24 : 30, weight: .semibold))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                Text(MacBGFormat.delta(s))
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                Text(s.updatedAt, style: .relative)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(10)
            .opacity(entry.isOld ? 0.55 : 1)
        } else {
            Text("Open LoopFollow to show BG here")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(8)
        }
    }
}

/// Fork: the Live Activity's text for a reading (LAFormat), for the Mac's widget.
enum MacBGFormat {
    static func glucose(_ s: GlucoseSnapshot) -> String {
        if let word = GlucoseDisplay.outOfRange(s.glucose) { return word }
        return value(s.glucose, unit: s.unit)
    }

    static func delta(_ s: GlucoseSnapshot) -> String {
        switch s.unit {
        case .mgdl:
            let v = Int(round(s.delta))
            return v > 0 ? "+\(v)" : "\(v)"
        case .mmol:
            let mmol = GlucoseConversion.toMmol(s.delta)
            let d = abs(mmol) < 0.05 ? 0 : mmol
            return (d > 0 ? "+" : d < 0 ? "-" : "") + String(format: "%.1f", abs(d))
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

    /// Red below the low line, yellow above the high line, green between, as the app's BG.
    static func color(_ s: GlucoseSnapshot) -> Color {
        let lines = LAAppGroupSettings.thresholdsMgdl()
        if s.glucose < lines.low { return .red }
        if s.glucose > lines.high { return .yellow }
        return .green
    }

    private static func value(_ mgdl: Double, unit: GlucoseSnapshot.Unit) -> String {
        switch unit {
        case .mgdl: return String(Int(round(mgdl)))
        case .mmol: return String(format: "%.1f", GlucoseConversion.toMmol(mgdl))
        }
    }
}
#endif

/// Fork: the BG widget, in the widget extension's bundle (LoopFollowLABundle).
struct BGHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: BGWidgetSnapshot.kind, provider: BGWidgetProvider()) { entry in
            BGWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.black }
                .widgetURL(URL(string: "\(AppGroupID.urlScheme)://la-tap"))
        }
        .configurationDisplayName("LoopFollow BG")
        .description("The latest reading, as the Live Activity shows it.")
        .supportedFamilies(BGWidgetSnapshot.families)
        .contentMarginsDisabled()
    }
}
