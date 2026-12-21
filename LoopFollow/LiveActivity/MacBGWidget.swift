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
    /// The executable of the BG widget's extension.
    private static let widgetExecutable = "LoopFollowLAExtensionExtension"
    private static let launchedBuildKey = "macBGWidgetLaunchedBuild"

    /// At launch: when this is a new build of the app on a Mac, ends the BG widget's process left from
    /// the older build, so macOS starts this build's widget at its next reload. macOS keeps a widget's
    /// process running across app updates, and it went on running the old widget's code for hours
    /// after a new build was installed. The app runs outside the App Sandbox on a Mac, so it may end
    /// its own widget's process. Does nothing on the iPhone.
    static func endWidgetFromOlderBuild() {
        #if targetEnvironment(macCatalyst)
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            guard UserDefaults.standard.string(forKey: launchedBuildKey) != build else { return }
            UserDefaults.standard.set(build, forKey: launchedBuildKey)
            let ended = widgetProcesses().filter { kill($0, SIGTERM) == 0 }
            if !ended.isEmpty {
                LogManager.shared.log(category: .general, message: "BG widget: ended its process from an older build; macOS starts build \(build)'s")
            }
            WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    #if targetEnvironment(macCatalyst)
        /// This user's processes running the widget's executable. The kernel keeps a process's name to
        /// its first MAXCOMLEN characters.
        private static func widgetProcesses() -> [pid_t] {
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
            var size = 0
            guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
            var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 16)
            size = processes.count * MemoryLayout<kinfo_proc>.stride
            guard sysctl(&mib, u_int(mib.count), &processes, &size, nil, 0) == 0 else { return [] }
            let name = String(widgetExecutable.prefix(Int(MAXCOMLEN)))
            let me = getpid()
            return processes.prefix(size / MemoryLayout<kinfo_proc>.stride).compactMap { process in
                var process = process
                let pid = process.kp_proc.p_pid
                guard pid > 0, pid != me else { return nil }
                let comm = withUnsafeBytes(of: &process.kp_proc.p_comm) { bytes in
                    String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
                }
                return comm == name ? pid : nil
            }
        }
    #endif
}
