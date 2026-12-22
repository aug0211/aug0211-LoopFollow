// LoopFollow
// MacAppGroupMirror.swift

// Fork-only: on a Mac where LoopFollow runs outside the App Sandbox and its BG widget inside it, macOS
// keeps the App Group's settings (UserDefaults(suiteName:)) in a different place for each: the app's in
// ~/Library/Preferences, the widget's in the group container. Files in the group container are shared
// by both. So the app copies its App Group settings to a file there (the card look, the BG range and
// colors, the graph's readings, the meal reminder, the widget's hub access), which the widget takes into
// its own settings each time it reloads; and the widget copies the settings it keeps for the app (its
// push token, its report) to another file, which the app takes in. Nothing happens on an iPhone, or
// where the app runs in the sandbox and the two already share their settings.

#if targetEnvironment(macCatalyst)
    import Foundation

    enum MacAppGroupMirror {
        /// The settings the widget keeps for the app; the app's copy never carries them.
        static let widgetKeys: Set<String> = ["la.mac.widgetPush", "la.mac.widgetDiagnostics"]

        private static let appFile = "app-group-settings.plist"
        private static let widgetFile = "widget-group-settings.plist"
        private static let importedAtKey = "la.mac.mirror.importedAt"
        private static let importedKeysKey = "la.mac.mirror.keys"

        private static var group: String { AppGroupID.current() }

        private static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

        private static var container: URL? {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        }

        /// In the App Sandbox: the widget always; the app where its build is sandboxed.
        static var sandboxed: Bool {
            ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
        }

        // MARK: - App

        /// The app copies its App Group settings for the widget. True when the copy changed.
        @discardableResult
        static func exportFromApp() -> Bool {
            guard !sandboxed, let container,
                  var values = UserDefaults.standard.persistentDomain(forName: group)
            else { return false }
            for key in widgetKeys {
                values.removeValue(forKey: key)
            }
            return write(values, to: container.appendingPathComponent(appFile))
        }

        /// The app takes in what the widget keeps for it.
        static func importIntoApp() {
            guard !sandboxed, let container, let defaults,
                  let values = read(container.appendingPathComponent(widgetFile))
            else { return }
            for key in widgetKeys {
                if let value = values[key] {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }

        // MARK: - Widget

        /// The widget takes in the app's settings when the app wrote them since it last did.
        static func importIntoWidget() {
            guard let container, let defaults else { return }
            let url = container.appendingPathComponent(appFile)
            guard let written = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                  written.timeIntervalSince1970 != defaults.double(forKey: importedAtKey),
                  let values = read(url)
            else { return }
            let keys = Set(values.keys).subtracting(widgetKeys)
            for key in keys {
                defaults.set(values[key], forKey: key)
            }
            // What the app no longer keeps, as the hub access once the Mac left the hub.
            let before = Set(defaults.stringArray(forKey: importedKeysKey) ?? [])
            for key in before.subtracting(keys) {
                defaults.removeObject(forKey: key)
            }
            defaults.set(Array(keys), forKey: importedKeysKey)
            defaults.set(written.timeIntervalSince1970, forKey: importedAtKey)
        }

        /// The widget copies what it keeps for the app.
        static func exportFromWidget() {
            guard let container, let defaults else { return }
            var values: [String: Any] = [:]
            for key in widgetKeys {
                if let value = defaults.object(forKey: key) { values[key] = value }
            }
            write(values, to: container.appendingPathComponent(widgetFile))
        }

        // MARK: - Files

        @discardableResult
        private static func write(_ values: [String: Any], to url: URL) -> Bool {
            if let old = read(url), NSDictionary(dictionary: old).isEqual(to: values) { return false }
            guard let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
            else { return false }
            return (try? data.write(to: url, options: [.atomic])) != nil
        }

        private static func read(_ url: URL) -> [String: Any]? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        }
    }
#endif
