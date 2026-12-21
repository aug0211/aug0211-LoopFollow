// LoopFollow
// LoopFollowLABundle.swift

import SwiftUI
import WidgetKit

@main
struct LoopFollowLABundle: WidgetBundle {
    var body: some Widget {
        #if !targetEnvironment(macCatalyst) // Fork: no Live Activity on a Mac
            LoopFollowLiveActivityWidget()
        #endif
        BGHomeWidget() // Fork: the BG widget, on the iPhone and on a Mac
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
            if #available(iOS 26.0, *) {
                MealReminderWidget()
            }
        #endif
    }
}
