// LoopFollow
// LACardLookSync.swift

// Fork-only: the app's side of the Live Activity card's look (Shared/LACardLook.swift). An iPhone sends
// its look with its client settings; a Mac takes the look of the iPhone that claimed it, with the meal
// reminder that phone's card counts down, from the hub (GET /v1/device/card), and keeps the address and
// widget token its BG widget reads the hub with while the app is closed (MacWidgetHub). HubClient.swift
// and MacBGWidget.swift only call in here.

import Foundation
import WidgetKit

extension LACardLook {
    /// The look this device's card has now. On an iPhone the BG color scheme and range come from the
    /// app's own settings, which its card follows (LiveActivityManager.writeThresholds); on a Mac,
    /// what its widget was last given.
    static var current: LACardLook {
        #if targetEnvironment(macCatalyst)
            inAppGroup
        #else
            var look = inAppGroup
            look.dynamicBGColor = Storage.shared.dynamicBGColor.value
            let range = UnitSettingsStore.shared.effectiveThresholds()
            look.low = range.low
            look.high = range.high
            return look
        #endif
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
            if lookChanged {
                LogManager.shared.log(category: .hub, message: "BG widget card look taken from the iPhone that claimed this Mac")
            }
            // As the Mac's own reminders have it, where the hub has not heard of a change yet.
            let mealChanged = MealCountdown.keepForMacCard(MealCountdown.shown(meal))
            if lookChanged || mealChanged { WidgetCenter.shared.reloadAllTimelines() }
        }
    #endif
}
