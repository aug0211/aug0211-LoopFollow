// LoopFollow
// LiveActivitySlimSettings.swift

// Fork-only Live Activity settings: the Slim style, the card color and the
// recent readings behind the Slim graphs. Kept out of LAAppGroupSettings.swift
// so upstream changes there merge cleanly.

#if !os(watchOS)

    import Foundation

    // MARK: - Style

    /// Layout of the lock screen card and the compact Dynamic Island.
    /// The layout is chosen on the phone when the activity renders, so it applies
    /// whether LoopFollow or LF Hub sends the updates.
    enum LiveActivityStyle: String, CaseIterable, Codable {
        /// Large BG with a 2×2 grid of metrics.
        case standard
        /// One row: BG, arrow and a small value on the left; a time and a detail line on the right.
        case slim

        var displayName: String {
            switch self {
            case .standard: "Standard"
            case .slim: "Slim"
            }
        }
    }

    // MARK: - Slim slot option

    /// One choice for a slot in the Slim layout: any grid metric, or one of the
    /// reading-time displays (which tick on their own between updates).
    enum SlimSlotOption: Hashable {
        case metric(LiveActivitySlotOption)
        /// Minutes and seconds since the last reading, counting up.
        case timeSinceReading
        /// Minutes and seconds until the next reading is due, counting down.
        case timeUntilNextReading
        /// Clock time of the last reading, 12-hour or 24-hour per `slimClock24h()`.
        case readingTime

        static let empty = SlimSlotOption.metric(.none)

        var isEmpty: Bool {
            self == .empty
        }

        var rawValue: String {
            switch self {
            case let .metric(option): option.rawValue
            case .timeSinceReading: "time.since"
            case .timeUntilNextReading: "time.until"
            case .readingTime: "time.clock"
            }
        }

        init?(rawValue: String) {
            switch rawValue {
            case "time.since": self = .timeSinceReading
            case "time.until": self = .timeUntilNextReading
            case "time.clock": self = .readingTime
            default:
                guard let option = LiveActivitySlotOption(rawValue: rawValue) else { return nil }
                self = .metric(option)
            }
        }

        var displayName: String {
            switch self {
            case let .metric(option): option.displayName
            case .timeSinceReading: "Time since reading"
            case .timeUntilNextReading: "Time until next reading"
            case .readingTime: "Time of last reading"
            }
        }

        /// Picker order: empty, the three reading-time displays, then every metric.
        static var allOptions: [SlimSlotOption] {
            [.empty, .timeSinceReading, .timeUntilNextReading, .readingTime]
                + LiveActivitySlotOption.allCases.filter { $0 != .none }.map { .metric($0) }
        }
    }

    // MARK: - Default Slim slot assignments

    enum SlimSlotDefaults {
        /// Lock screen: next to the arrow, top right, bottom right first, bottom right second.
        static let lockScreen: [SlimSlotOption] = [.metric(.delta), .timeSinceReading, .metric(.iob), .metric(.cob)]
        /// Compact Dynamic Island: after the BG on the left, then the two values on the right.
        static let dynamicIsland: [SlimSlotOption] = [.metric(.delta), .metric(.cob), .metric(.iob)]
    }

    // MARK: - CarPlay and watch Smart Stack time

    /// How CarPlay and the watch Smart Stack show when the reading came in.
    enum CarPlayTimeStyle: String, CaseIterable {
        /// "2:49 PM": the reading's time, which never has to tick.
        case clock
        /// "2:05", counting up from the reading.
        case timer
        /// "2m", counting up from the reading.
        case minutes

        var displayName: String {
            switch self {
            case .clock: "Clock"
            case .timer: "Timer"
            case .minutes: "Minutes"
            }
        }
    }

    // MARK: - App Group settings

    extension LAAppGroupSettings {
        enum SlimKeys {
            static let style = "la.style"
            static let slimLockScreenSlots = "la.slim.lockScreenSlots"
            static let slimDynamicIslandSlots = "la.slim.dynamicIslandSlots"
            static let slimClock24h = "la.slim.clock24h"
            static let cardColor = "la.cardColor"
            /// Named before Standard had a graph; kept so the setting carries over.
            static let lockScreenGraph = "la.slim.lockScreenGraph"
            /// Holds "off" or a graph name from when there were two graph styles;
            /// kept so an Off choice carries over.
            static let islandGraph = "la.slim.islandGraphStyle"
            static let slimCompactArrow = "la.slim.compactArrow"
            static let dynamicBGColor = "la.dynamicBGColor"
            static let carPlayGraph = "la.carPlay.graph"
            static let carPlayTime = "la.carPlay.time"
        }

        /// One instance, so SwiftUI's @AppStorage sees changes made through these functions.
        static let slimStore = UserDefaults(suiteName: AppGroupID.current())

        // MARK: - Style

        static func setStyle(_ style: LiveActivityStyle) {
            slimStore?.set(style.rawValue, forKey: SlimKeys.style)
        }

        static func style() -> LiveActivityStyle {
            guard let raw = slimStore?.string(forKey: SlimKeys.style) else { return .standard }
            return LiveActivityStyle(rawValue: raw) ?? .standard
        }

        // MARK: - Slim slots

        static func setSlimLockScreenSlots(_ slots: [SlimSlotOption]) {
            setSlimSlots(slots, count: SlimSlotDefaults.lockScreen.count, key: SlimKeys.slimLockScreenSlots)
        }

        /// Next to the arrow, top right, bottom right first, bottom right second.
        static func slimLockScreenSlots() -> [SlimSlotOption] {
            slimSlots(key: SlimKeys.slimLockScreenSlots, fallback: SlimSlotDefaults.lockScreen)
        }

        static func setSlimDynamicIslandSlots(_ slots: [SlimSlotOption]) {
            setSlimSlots(slots, count: SlimSlotDefaults.dynamicIsland.count, key: SlimKeys.slimDynamicIslandSlots)
        }

        /// After the BG on the left, right first, right second.
        static func slimDynamicIslandSlots() -> [SlimSlotOption] {
            slimSlots(key: SlimKeys.slimDynamicIslandSlots, fallback: SlimSlotDefaults.dynamicIsland)
        }

        private static func setSlimSlots(_ slots: [SlimSlotOption], count: Int, key: String) {
            var raw = slots.prefix(count).map(\.rawValue)
            while raw.count < count {
                raw.append(SlimSlotOption.empty.rawValue)
            }
            slimStore?.set(raw, forKey: key)
        }

        private static func slimSlots(key: String, fallback: [SlimSlotOption]) -> [SlimSlotOption] {
            guard let raw = slimStore?.stringArray(forKey: key), raw.count == fallback.count else {
                return fallback
            }
            return raw.map { SlimSlotOption(rawValue: $0) ?? .empty }
        }

        // MARK: - Slim clock format

        static func setSlimClock24h(_ value: Bool) {
            slimStore?.set(value, forKey: SlimKeys.slimClock24h)
        }

        /// True shows "Time of last reading" as 14:49, false as 2:49 PM.
        static func slimClock24h() -> Bool {
            slimStore?.bool(forKey: SlimKeys.slimClock24h) ?? false
        }

        // MARK: - Slim compact arrow

        static func setSlimCompactArrow(_ value: Bool) {
            slimStore?.set(value, forKey: SlimKeys.slimCompactArrow)
        }

        /// True shows the trend arrow after the BG on the compact island's left: "87 → (-4)".
        static func slimCompactArrow() -> Bool {
            slimStore?.bool(forKey: SlimKeys.slimCompactArrow) ?? false
        }

        // MARK: - Card color

        static func setCardColor(_ value: Bool) {
            slimStore?.set(value, forKey: SlimKeys.cardColor)
        }

        /// True (default) tints the lock screen card by BG in LoopFollow's static or
        /// dynamic BG colors; false keeps it dark and see-through. Both styles.
        static func cardColor() -> Bool {
            slimStore?.object(forKey: SlimKeys.cardColor) as? Bool ?? true
        }

        // MARK: - Slim graphs

        static func setLockScreenGraph(_ value: Bool) {
            slimStore?.set(value, forKey: SlimKeys.lockScreenGraph)
        }

        /// True draws the LoopFollow sparkline on the lock screen card: a row under
        /// the top row in Standard, between the left values and the right column in Slim.
        static func lockScreenGraph() -> Bool {
            slimStore?.bool(forKey: SlimKeys.lockScreenGraph) ?? false
        }

        static func setIslandGraph(_ value: Bool) {
            slimStore?.set(value ? "loopFollow" : "off", forKey: SlimKeys.islandGraph)
        }

        /// True (default) draws the LoopFollow sparkline in the expanded Dynamic Island, both styles.
        static func islandGraph() -> Bool {
            slimStore?.string(forKey: SlimKeys.islandGraph) != "off"
        }

        // MARK: - CarPlay and watch Smart Stack

        static func setCarPlayGraph(_ value: Bool) {
            slimStore?.set(value, forKey: SlimKeys.carPlayGraph)
        }

        /// True draws the graph on CarPlay and in the watch Smart Stack. Off by default.
        static func carPlayGraph() -> Bool {
            slimStore?.bool(forKey: SlimKeys.carPlayGraph) ?? false
        }

        static func setCarPlayTime(_ value: CarPlayTimeStyle) {
            slimStore?.set(value.rawValue, forKey: SlimKeys.carPlayTime)
        }

        /// How CarPlay and the watch Smart Stack show the reading's time. Clock by default.
        static func carPlayTime() -> CarPlayTimeStyle {
            guard let raw = slimStore?.string(forKey: SlimKeys.carPlayTime) else { return .clock }
            return CarPlayTimeStyle(rawValue: raw) ?? .clock
        }

        // MARK: - BG color scheme

        /// Mirrors the app's "Dynamic BG Color" so the extension colors BG the same way.
        static func setDynamicBGColor(_ value: Bool) {
            slimStore?.set(value, forKey: SlimKeys.dynamicBGColor)
        }

        static func dynamicBGColor() -> Bool {
            slimStore?.bool(forKey: SlimKeys.dynamicBGColor) ?? false
        }
    }

    // MARK: - Recent readings

    /// The last few hours of readings for the Slim graphs. The app saves what it
    /// fetched, and the extension adds every reading it renders, so the graphs
    /// fill in even while LF Hub sends the updates and the app is asleep.
    enum LARecentReadings {
        struct Reading: Codable, Equatable {
            /// Seconds since 1970.
            let date: TimeInterval
            let mgdl: Double
        }

        /// The LoopFollow sparkline spans 3 hours; keep a little more.
        static let keep: TimeInterval = 3 * 3600 + 10 * 60
        /// Readings closer together than this are the same reading from two sources.
        static let sameReading: TimeInterval = 60

        private static let key = "la.recentReadings"

        private static var defaults: UserDefaults? {
            LAAppGroupSettings.slimStore
        }

        /// Oldest first.
        static func load() -> [Reading] {
            guard let data = defaults?.data(forKey: key),
                  let readings = try? JSONDecoder().decode([Reading].self, from: data)
            else { return [] }
            return readings
        }

        /// Adds readings, replacing any saved within a minute of one, and drops
        /// anything older than `keep` before the newest.
        static func merge(_ new: [Reading]) {
            let saved = load()
            let merged = combine(saved, new)
            if merged != saved, let data = try? JSONEncoder().encode(merged) {
                defaults?.set(data, forKey: key)
            }
        }

        /// Saved readings plus `extra`, without saving.
        static func combine(_ saved: [Reading], _ extra: [Reading]) -> [Reading] {
            var result = saved
            for reading in extra where reading.mgdl > 0 {
                result.removeAll { abs($0.date - reading.date) < sameReading }
                result.append(reading)
            }
            result.sort { $0.date < $1.date }
            guard let newest = result.last?.date else { return [] }
            return result.filter { $0.date >= newest - keep }
        }
    }
#endif
