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
    /// On a Mac: the Mac app's widget, or the iPhone app's, which macOS also offers on a Mac with
    /// Apple silicon where Xcode built the iPhone app, reading the Mac app's App Group. Either one
    /// is the Mac's widget there.
    static var onMac: Bool {
        #if targetEnvironment(macCatalyst)
            true
        #else
            ProcessInfo.processInfo.isiOSAppOnMac
        #endif
    }

    /// The widget's kind; the app asks WidgetKit to reload it by this (BGWidgetReload). A Mac's has
    /// its own, so it is never taken for the iPhone's widget (From iPhone) or an older one.
    static var kind: String { onMac ? "LoopFollowLiveActivityMac" : "LoopFollowBG" }

    /// The widget's name and description in the widget gallery.
    static var displayName: String { onMac ? "LoopFollow Live Activity" : "LoopFollow BG" }
    static var summary: String {
        onMac ? "Your iPhone's Live Activity card: BG, the timer, IOB, COB, Rec. and Basal, the graph, the meal reminder and the override strip."
            : "The latest reading, as the Live Activity shows it."
    }

    /// When the widget asks to be reloaded: in five minutes; on a Mac, which fetches the reading from
    /// LF Hub itself, just after the next reading should be on the hub (`readingLag` after the next
    /// five-minute mark from the last reading), so the widget is not up to five minutes behind the
    /// iPhone. A reading that is late is looked for again each minute, for a few minutes only, so a
    /// sensor gap does not spend macOS's reload budget.
    static func nextReload(after snapshot: GlucoseSnapshot?, now: Date) -> Date {
        let interval: TimeInterval = 5 * 60
        guard onMac, let snapshot else { return now.addingTimeInterval(interval) }
        let age = now.timeIntervalSince(snapshot.updatedAt)
        if age > interval + readingLag - 10, age < interval + lateFor {
            return now.addingTimeInterval(60)
        }
        var at = snapshot.updatedAt.addingTimeInterval(interval + readingLag)
        while at < now.addingTimeInterval(60) {
            at.addTimeInterval(interval)
        }
        return at
    }

    /// How long after a reading is taken LF Hub has it, with room to spare: it takes 8 to 15 seconds.
    private static let readingLag: TimeInterval = 40
    /// How long past its time a late reading is looked for each minute.
    private static let lateFor: TimeInterval = 4 * 60

    /// GlucoseSnapshotStore's file in the App Group.
    private static let fileName = "glucose_snapshot.json"

    /// A reading this old shows dimmed: nothing newer has come since.
    static let oldAfter: TimeInterval = 15 * 60

    /// The sizes offered: on a Mac, the Standard Live Activity card's; on the iPhone, the Lock
    /// Screen's too.
    static var families: [WidgetFamily] {
        #if targetEnvironment(macCatalyst)
            [.systemMedium]
        #else
            onMac ? [.systemMedium] : [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline]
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

    /// Fork: keeps a reading the widget fetched itself (MacWidgetFetch), as GlucoseSnapshotStore does.
    static func save(_ snapshot: GlucoseSnapshot) {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroupID.current())
        else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: container.appendingPathComponent(fileName, isDirectory: false), options: [.atomic])
    }
}

struct BGWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: GlucoseSnapshot?
    /// Fork: on a Mac, the meal reminder the iPhone's card counts down at this entry's time.
    var meal: MealCountdown? = nil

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
        #if targetEnvironment(macCatalyst)
            MacAppGroupMirror.importIntoWidget() // Fork: the Mac app's settings (MacAppGroupMirror)
        #endif
        completion(BGWidgetEntry(date: Date(), snapshot: BGWidgetSnapshot.load()))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<BGWidgetEntry>) -> Void) {
        // Fork: on a Mac the widget first fetches from LF Hub itself, so it stays current with
        // LoopFollow closed there.
        guard BGWidgetSnapshot.onMac else {
            completion(timeline())
            return
        }
        #if targetEnvironment(macCatalyst)
            MacAppGroupMirror.importIntoWidget() // the Mac app's settings, as the hub access (MacAppGroupMirror)
        #endif
        MacWidgetDiagnostics.update { state in
            state.timelines += 1
            state.timelineAt = Date()
        }
        #if targetEnvironment(macCatalyst)
            if MacWidgetReplaced.byAnotherBuild { // a new build is installed: its widget takes over at the next reload
                let now = Date()
                completion(Timeline(entries: timeline().entries, policy: .after(now.addingTimeInterval(5))))
                MacWidgetReplaced.endProcess()
                return
            }
        #endif
        Task {
            await MacWidgetFetch.refresh()
            #if targetEnvironment(macCatalyst)
                MacAppGroupMirror.exportFromWidget()
            #endif
            completion(timeline())
        }
    }

    private func timeline() -> Timeline<BGWidgetEntry> {
        let now = Date()
        let snapshot = BGWidgetSnapshot.load()
        var dates = [now]
        if let snapshot {
            let old = snapshot.updatedAt.addingTimeInterval(BGWidgetSnapshot.oldAfter)
            if old > now { dates.append(old) }
        }
        // On a Mac, the meal reminder turns to Eat now at its time, and leaves 10 minutes later.
        let meal = BGWidgetSnapshot.onMac ? MealCountdown.forMacCard(now: now) : nil
        if let meal {
            var after = now
            while let change = meal.nextChange(after: after) {
                dates.append(change)
                after = change
            }
        }
        let entries = dates.sorted().map { date in
            BGWidgetEntry(date: date, snapshot: snapshot, meal: meal.flatMap { $0.phase(at: date) != nil ? $0 : nil })
        }
        return Timeline(entries: entries, policy: .after(BGWidgetSnapshot.nextReload(after: snapshot, now: now)))
    }
}

#if !targetEnvironment(macCatalyst)
struct BGWidgetView: View {
    let entry: BGWidgetEntry

    @Environment(\.widgetFamily) private var family
    /// Fork: the tinted and clear Home Screen draw the widget in one color, as a Mac's desktop
    /// does: the card then goes without its fills (`laMonochrome`).
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if BGWidgetSnapshot.onMac {
            MacBGWidgetView(entry: entry) // Fork: this iPhone build's widget, on a Mac
        } else if let s = entry.snapshot {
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
                // Set here, not in the card: CarPlay and the watch Smart Stack show it as it is.
                SmallActivityView(snapshot: s)
                    .environment(\.laMonochrome, renderingMode != .fullColor)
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
struct BGWidgetView: View {
    let entry: BGWidgetEntry

    var body: some View {
        MacBGWidgetView(entry: entry)
    }
}
#endif

/// Fork: the BG widget on a Mac: the iPhone's Standard Live Activity card, with the meal reminder
/// its card counts down (MacStandardCard), as the iPhone that claimed the Mac sets it (LACardLook).
struct MacBGWidgetView: View {
    let entry: BGWidgetEntry

    var body: some View {
        if let s = entry.snapshot {
            MacStandardCard(snapshot: s, meal: entry.meal)
                .environment(\.laActivityStale, entry.isOld)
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

/// Fork: the BG widget, in the widget extension's bundle (LoopFollowLABundle).
struct BGHomeWidget: Widget {
    var body: some WidgetConfiguration {
        let configuration = StaticConfiguration(kind: BGWidgetSnapshot.kind, provider: BGWidgetProvider()) { entry in
            BGWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.black }
                .widgetURL(URL(string: "\(AppGroupID.urlScheme)://la-tap"))
        }
        .configurationDisplayName(BGWidgetSnapshot.displayName)
        .description(BGWidgetSnapshot.summary)
        .supportedFamilies(BGWidgetSnapshot.families)
        .contentMarginsDisabled()
        #if targetEnvironment(macCatalyst)
            // Fork: on a Mac (macOS 26 and later), LF Hub pushes the widget a reload on each new reading.
            if #available(iOS 26.0, *) {
                return configuration.pushHandler(MacBGWidgetPushHandler.self)
            }
        #endif
        return configuration
    }
}
