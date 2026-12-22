// LoopFollow
// MacBGWidget.swift

// Fork-only: on a Mac there is no Live Activity, whose refresh keeps what the BG widget shows: the
// reading (GlucoseSnapshotStore) and the readings of its graph (LARecentReadings). The Mac app keeps
// them here instead, with each new reading, so its own BG widget (BGHomeWidget) shows the iPhone's
// card and a click opens LoopFollow on the Mac. BGData.swift and AppDelegate.swift only call in here.

import Foundation
#if targetEnvironment(macCatalyst)
    import WidgetKit
#endif

enum MacBGWidget {
    /// After each new reading. Does nothing on the iPhone, where the Live Activity keeps it.
    static func keepReading(_ entries: [ShareGlucoseData], newest: TimeInterval) {
        #if targetEnvironment(macCatalyst)
            LARecentReadings.record(entries, newest: newest)
            Task { await HubClient.shared.takeCardLook() } // the iPhone's card and meal reminder, with each reading
            if !LACardLook.hasPhoneRange { // the iPhone's range, once its card came (LACardLook)
                let lines = UnitSettingsStore.shared.effectiveThresholds()
                LAAppGroupSettings.setThresholds(lowMgdl: lines.low, highMgdl: lines.high)
            }
            MacAppGroupMirror.exportFromApp() // the widget's copy of the App Group settings, before it reloads
            guard let snapshot = GlucoseSnapshotBuilder.build(from: StorageCurrentGlucoseStateProvider()) else { return }
            GlucoseSnapshotStore.shared.save(snapshot)
        #endif
    }
}

extension MacBGWidget {
    private static let launchedBuildKey = "macBGWidgetLaunchedBuild"

    /// At launch: when this is a new build of the app on a Mac, asks for the BG widget's reload a few
    /// times. macOS keeps the older build's widget process running, and at the first reload it ends
    /// itself (MacWidgetReplaced); this build's widget answers the next. Does nothing on the iPhone.
    static func reloadAfterUpdate() {
        #if targetEnvironment(macCatalyst)
            guard UserDefaults.standard.string(forKey: launchedBuildKey) != appBuild else { return }
            UserDefaults.standard.set(appBuild, forKey: launchedBuildKey)
            reloadUntilReplaced()
        #endif
    }

    /// With each reading: the same when the widget says it runs a build more than `staleAfter` older
    /// than the app's (MacWidgetDiagnostics, which the widget keeps), at most once in `staleAfter`. An
    /// app build and its widget's are stamped a minute or two apart.
    static func reloadStaleWidget() {
        #if targetEnvironment(macCatalyst)
            guard let widget = MacWidgetDiagnostics.load()?.build.flatMap(buildTime),
                  let app = buildTime(appBuild),
                  app.timeIntervalSince(widget) > staleAfter,
                  Date().timeIntervalSince(lastReloadAt) > staleAfter
            else { return }
            reloadUntilReplaced()
        #endif
    }

    #if targetEnvironment(macCatalyst)
        private static let staleAfter: TimeInterval = 10 * 60
        private static var lastReloadAt = Date.distantPast

        private static var appBuild: String {
            Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        }

        /// A build number's time: YYYYMMDD.HHMM (Scripts/mac-build-number.sh); nil for another.
        private static func buildTime(_ build: String) -> Date? {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd.HHmm"
            return formatter.date(from: build)
        }

        /// The first reload ends the older widget's process, about two seconds after it is answered;
        /// the later ones start the installed build's.
        private static func reloadUntilReplaced() {
            lastReloadAt = Date()
            for delay in [0.0, 8, 30] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
        }
    #endif
}
