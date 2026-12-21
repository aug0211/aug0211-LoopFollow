// LoopFollow
// LACardLook.swift

// Fork-only: the Live Activity card's look as the iPhone sets it (slots, card color, graph, clock),
// for the BG widget of a Mac that iPhone claimed on LF Hub. The iPhone sends it with its client
// settings; the Mac takes it from the hub (GET /v1/device/card) and draws its card the same.
// HubClient.swift only calls in here.

import Foundation
import WidgetKit

struct LACardLook: Codable, Equatable {
    /// The card's slots, as SlimSlotOption raw values: the first beside the BG, the second at the
    /// far right, the last two on the pill.
    var slots: [String]
    var cardColor: Bool
    var graph: Bool
    var clock24h: Bool
    var dynamicBGColor: Bool

    /// The client setting the hub keeps it in.
    static let clientSettingKey = "laCard"

    /// The look this device's card has now.
    static var current: LACardLook {
        LACardLook(
            slots: LAAppGroupSettings.slimLockScreenSlots().map(\.rawValue),
            cardColor: LAAppGroupSettings.cardColor(),
            graph: LAAppGroupSettings.carPlayGraph(),
            clock24h: LAAppGroupSettings.slimClock24h(),
            dynamicBGColor: LAAppGroupSettings.dynamicBGColor()
        )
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

    /// A Mac takes the look of the iPhone that claimed it, and its widget redraws when it changed.
    /// Main thread.
    func apply() {
        guard self != Self.current else { return }
        LAAppGroupSettings.setSlimLockScreenSlots(slots.map { SlimSlotOption(rawValue: $0) ?? .empty })
        LAAppGroupSettings.setCardColor(cardColor)
        LAAppGroupSettings.setCarPlayGraph(graph)
        LAAppGroupSettings.setSlimClock24h(clock24h)
        LAAppGroupSettings.setDynamicBGColor(dynamicBGColor)
        LogManager.shared.log(category: .hub, message: "BG widget card look taken from the iPhone that claimed this Mac")
        WidgetCenter.shared.reloadAllTimelines()
    }
}
