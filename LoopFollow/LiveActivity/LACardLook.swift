// LoopFollow
// LACardLook.swift

// Fork-only: the Live Activity card's look as the iPhone sets it (style, slots, card color, graphs,
// clock), for the BG widget of a Mac that iPhone claimed on LF Hub, with the meal reminder the
// iPhone's card counts down. The iPhone sends its look with its client settings (its meal reminder
// already goes there); the Mac takes both from the hub (GET /v1/device/card) and draws its card the
// same. HubClient.swift and MacBGWidget.swift only call in here.

import Foundation
import WidgetKit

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

    /// The look this device's card has now. On an iPhone the BG color scheme and range come from
    /// the app's own settings, which its card follows (LiveActivityManager.writeThresholds); on a
    /// Mac, what its widget was last given.
    static var current: LACardLook {
        #if targetEnvironment(macCatalyst)
            let dynamicBGColor = LAAppGroupSettings.dynamicBGColor()
            let range = LAAppGroupSettings.thresholdsMgdl()
        #else
            let dynamicBGColor = Storage.shared.dynamicBGColor.value
            let range = UnitSettingsStore.shared.effectiveThresholds()
        #endif
        return LACardLook(
            slots: LAAppGroupSettings.slimLockScreenSlots().map(\.rawValue),
            cardColor: LAAppGroupSettings.cardColor(),
            graph: LAAppGroupSettings.carPlayGraph(),
            clock24h: LAAppGroupSettings.slimClock24h(),
            dynamicBGColor: dynamicBGColor,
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

    /// An iPhone sends its card's look with its client settings; it goes again when it changes.
    static func addClientSetting(to settings: inout [String: Any]) {
        #if !targetEnvironment(macCatalyst)
            guard let data = try? JSONEncoder().encode(current),
                  let json = try? JSONSerialization.jsonObject(with: data)
            else { return }
            settings[clientSettingKey] = json
        #endif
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

    /// A Mac takes the look of the iPhone that claimed it. True when it changed. Main thread.
    func apply() -> Bool {
        let current = Self.current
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
        LogManager.shared.log(category: .hub, message: "BG widget card look taken from the iPhone that claimed this Mac")
        return true
    }

    /// The hub has no card from the iPhone that claimed this Mac: that iPhone runs a version that
    /// does not send it, or no iPhone claimed the Mac. Said once a launch, in the log.
    @MainActor private static var saidNoCard = false
    @MainActor static func noCard() {
        guard !saidNoCard else { return }
        saidNoCard = true
        LogManager.shared.log(category: .hub, message: "BG widget: LF Hub has no Live Activity card from the iPhone that claimed this Mac yet; it comes once that iPhone runs a version that sends it")
    }

    #if targetEnvironment(macCatalyst)
        /// The hub's answer also carries the meal reminder the iPhone's card counts down.
        struct Card: Decodable {
            let meal: MealCountdown?
        }

        /// A Mac takes the card of the iPhone that claimed it, as the hub answered: its look and its
        /// meal reminder. The widget redraws when either changed. Main thread.
        static func take(_ data: Data) {
            let look = try? JSONDecoder().decode(LACardLook.self, from: data)
            let meal = (try? JSONDecoder().decode(Card.self, from: data))?.meal
            let lookChanged = look?.apply() ?? false
            let mealChanged = MealCountdown.keepForMacCard(meal)
            if lookChanged || mealChanged { WidgetCenter.shared.reloadAllTimelines() }
        }
    #endif
}
