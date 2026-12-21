// LoopFollow
// MacBGWidgetPushHandler.swift

// Fork-only: receives the Mac BG widget's WidgetKit push token (macOS 26 and later) and keeps it in the
// App Group (MacWidgetHub). The Mac app uploads it to LF Hub, which then pushes the widget a reload on
// each new reading, as it does for the watch complication; the widget fetches what it shows itself
// (MacWidgetFetch), so it stays current with LoopFollow closed on the Mac.

#if targetEnvironment(macCatalyst)
    import Foundation
    import WidgetKit

    @available(iOS 26.0, *)
    struct MacBGWidgetPushHandler: WidgetPushHandler {
        init() {}

        func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {
            MacWidgetDiagnostics.update { state in
                state.pushCalls += 1
                state.pushAt = Date()
                state.pushKinds = widgets.map(\.kind)
            }
            MacWidgetHub.push = MacWidgetHub.Push(
                token: pushInfo.token.map { String(format: "%02x", $0) }.joined(),
                active: widgets.contains { $0.kind == BGWidgetSnapshot.kind },
                widgetBundleId: Bundle.main.bundleIdentifier
            )
            MacAppGroupMirror.exportFromWidget()
        }
    }
#endif
