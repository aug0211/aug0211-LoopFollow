// LoopFollow
// LACardLook.swift

// Fork-only: the Live Activity card's look as the iPhone sets it (style, slots, card color, graphs,
// clock, BG color scheme and range), for the BG widget of a Mac that iPhone claimed on LF Hub. The
// iPhone sends its look with its client settings; on the Mac both the app (GET /v1/device/card) and
// the widget itself (GET /v1/widget, MacWidgetFetch) take it into the App Group, and the widget draws
// its card from there. The app's side is in LACardLookSync.swift.

#if os(iOS)
    import Foundation

    struct LACardLook: Codable, Equatable {
        /// The small card's slots, as SlimSlotOption raw values: the first beside the BG, the second at
        /// the far right, the last two on the pill.
        var slots: [String]
        var cardColor: Bool
        var graph: Bool
        var clock24h: Bool
        var dynamicBGColor: Bool
        /// The Standard card's grid, as LiveActivitySlotOption raw values; nil from an older iPhone.
        var standardSlots: [String]?
        /// The Standard card's graph; nil from an older iPhone.
        var lockScreenGraph: Bool?
        /// The card's style, "standard" or "slim"; nil from an older iPhone.
        var style: String?
        /// The BG range the card's color strength follows, in mg/dL; nil from an older iPhone.
        var low: Double?
        var high: Double?

        /// The client setting the hub keeps it in.
        static let clientSettingKey = "laCard"

        /// The look the App Group holds: what this device's card or widget draws.
        static var inAppGroup: LACardLook {
            let range = LAAppGroupSettings.thresholdsMgdl()
            return LACardLook(
                slots: LAAppGroupSettings.slimLockScreenSlots().map(\.rawValue),
                cardColor: LAAppGroupSettings.cardColor(),
                graph: LAAppGroupSettings.carPlayGraph(),
                clock24h: LAAppGroupSettings.slimClock24h(),
                dynamicBGColor: LAAppGroupSettings.dynamicBGColor(),
                standardSlots: LAAppGroupSettings.slots().map(\.rawValue),
                lockScreenGraph: LAAppGroupSettings.lockScreenGraph(),
                style: LAAppGroupSettings.style().rawValue,
                low: range.low,
                high: range.high
            )
        }

        /// The Mac's widget has the iPhone's BG range; until then it has the Mac's (MacBGWidget).
        private static let phoneRangeKey = "la.mac.phoneRange"
        static var hasPhoneRange: Bool {
            LAAppGroupSettings.slimStore?.bool(forKey: phoneRangeKey) ?? false
        }

        /// This look over `base`: what an older iPhone does not send stays as it is.
        private func over(_ base: LACardLook) -> LACardLook {
            var look = self
            look.standardSlots = standardSlots ?? base.standardSlots
            look.lockScreenGraph = lockScreenGraph ?? base.lockScreenGraph
            look.style = style ?? base.style
            look.low = low ?? base.low
            look.high = high ?? base.high
            return look
        }

        /// A Mac's app or widget takes the look of the iPhone that claimed the Mac into the App Group.
        /// True when it changed.
        func apply() -> Bool {
            let current = Self.inAppGroup
            let look = over(current)
            guard look != current else { return false }
            LAAppGroupSettings.setSlimLockScreenSlots(look.slots.map { SlimSlotOption(rawValue: $0) ?? .empty })
            LAAppGroupSettings.setCardColor(look.cardColor)
            LAAppGroupSettings.setCarPlayGraph(look.graph)
            LAAppGroupSettings.setSlimClock24h(look.clock24h)
            LAAppGroupSettings.setDynamicBGColor(look.dynamicBGColor)
            if let standard = look.standardSlots {
                var grid = standard.map { LiveActivitySlotOption(rawValue: $0) ?? LiveActivitySlotOption.none }
                while grid.count < 4 {
                    grid.append(LiveActivitySlotOption.none)
                }
                LAAppGroupSettings.setSlots(grid)
            }
            if let graph = look.lockScreenGraph { LAAppGroupSettings.setLockScreenGraph(graph) }
            if let raw = look.style, let style = LiveActivityStyle(rawValue: raw) { LAAppGroupSettings.setStyle(style) }
            if let low = look.low, let high = look.high {
                LAAppGroupSettings.setThresholds(lowMgdl: low, highMgdl: high)
                LAAppGroupSettings.slimStore?.set(true, forKey: Self.phoneRangeKey)
            }
            return true
        }
    }
#endif
