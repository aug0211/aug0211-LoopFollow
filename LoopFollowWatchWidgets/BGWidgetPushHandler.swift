// LoopFollow
// BGWidgetPushHandler.swift

import Foundation
import WidgetKit

/// Receives the BG complication's WidgetKit push token (watchOS 26 and later) and keeps it in the
/// App Group. The watch app sends it on to the iPhone, which uploads it to LoopFollow Hub; the hub
/// then pushes the complication a reload each time Nightscout has a new reading.
@available(iOS 26.0, watchOS 26.0, *)
struct BGWidgetPushHandler: WidgetPushHandler {
    static let complicationKind = "BGComplication"

    init() {}

    func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {
        ComplicationDiagnostics.update { state in
            state.tokenCalls += 1
            state.tokenKinds = widgets.map(\.kind)
        }
        WatchWidgetPush(
            token: pushInfo.token.map { String(format: "%02x", $0) }.joined(),
            active: widgets.contains { $0.kind == Self.complicationKind },
            appBundleId: nil,
            widgetBundleId: Bundle.main.bundleIdentifier,
            savedAt: Date()
        ).saveToAppGroup()
    }
}
