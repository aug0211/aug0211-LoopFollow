// LoopFollow
// BGWidgetReload.swift

import Foundation
import WidgetKit

/// Fork: the BG widget (BGHomeWidget in the widget extension) shows the reading the app keeps in the
/// App Group. Once a new reading is kept, WidgetKit is asked to reload it; other changes, as IOB or
/// COB, ask at most every five minutes, so the widget's reload budget lasts. The widget also reads
/// the file again every five minutes itself.
enum BGWidgetReload {
    /// BGWidgetSnapshot.kind in the widget extension.
    #if targetEnvironment(macCatalyst)
        private static let kind = "LoopFollowLiveActivityMac"
    #else
        private static let kind = "LoopFollowBG"
    #endif

    private static let lock = NSLock()
    private static var lastReading: Date?
    private static var lastAsked = Date.distantPast

    static func kept(_ snapshot: GlucoseSnapshot) {
        let now = Date()
        let ask = lock.withLock { () -> Bool in
            guard snapshot.updatedAt != lastReading || now.timeIntervalSince(lastAsked) >= 5 * 60 else { return false }
            lastReading = snapshot.updatedAt
            lastAsked = now
            return true
        }
        if ask { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }
}
