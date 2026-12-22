// LoopFollow
// MacWidgetReplaced.swift

// Fork-only: macOS keeps a BG widget's process running when a new build of LoopFollow replaces it on
// disk. The process goes on with the older build's code against the new build's files, which can draw
// the widget black or leave it as it was, for hours. The Mac app may not end it (it runs in the App
// Sandbox), so the widget ends itself: at each reload it compares the build it was started from with
// the one now on disk, and macOS starts the installed build's widget for the next reload.

#if targetEnvironment(macCatalyst)
    import Foundation

    enum MacWidgetReplaced {
        /// The build this process was started from: its Info.plist as read then.
        private static let running = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

        /// The build in the widget's place on disk now; nil when it cannot be read.
        private static var installed: String? {
            let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return nil }
            return plist["CFBundleVersion"] as? String
        }

        /// Another build has taken this one's place.
        static var byAnotherBuild: Bool {
            guard let running, let installed else { return false }
            return installed != running
        }

        /// Ends this process once the reload it answered has been drawn.
        static func endProcess() {
            MacWidgetDiagnostics.update { state in
                state.ended = "\(running ?? "?") ended for \(installed ?? "?")"
                state.endedAt = Date()
            }
            MacAppGroupMirror.exportFromWidget()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) }
        }
    }
#endif
