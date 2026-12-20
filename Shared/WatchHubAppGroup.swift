// LoopFollow
// WatchHubAppGroup.swift

import Foundation

/// What the watch app shares with its notification extension about LoopFollow Hub, as
/// HubAppGroup does on the iPhone. The watch's device key stays in the app: the
/// extension's one hub call, the delivery receipt, needs no key.
enum WatchHubAppGroup {
    private static let hubURLKey = "watchHubURL"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: AppGroupID.current())
    }

    /// The hub's address while the watch is a device of it; nil otherwise.
    static var hubURL: String? {
        get {
            guard let url = defaults?.string(forKey: hubURLKey), !url.isEmpty else { return nil }
            return url
        }
        set {
            if let newValue {
                defaults?.set(newValue, forKey: hubURLKey)
            } else {
                defaults?.removeObject(forKey: hubURLKey)
            }
        }
    }

    #if os(watchOS)
        /// Fork: a file in the App Group that only an unlocked watch can read (complete file protection),
        /// so the notification extension can tell a watch off the wrist, locked, from one being worn.
        private static var lockProbeURL: URL? {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroupID.current())?
                .appendingPathComponent("watch-unlocked-probe")
        }

        /// Fork: the watch app, open and so unlocked, leaves the probe once.
        static func writeLockProbe() {
            guard let url = lockProbeURL, !FileManager.default.fileExists(atPath: url.path) else { return }
            try? Data("unlocked".utf8).write(to: url, options: [.atomic, .completeFileProtection])
        }

        /// Fork: the watch is locked, off the wrist: the probe is there but cannot be read. Nil while
        /// there is no probe yet, as before the app first opens.
        static var isLocked: Bool? {
            guard let url = lockProbeURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
            return (try? Data(contentsOf: url)) == nil
        }
    #endif

    /// Tells the hub an alarm push reached the watch, so it stops sending it again. The
    /// receipt token is the credential; the request carries no key and no body. The alarm
    /// shows once this returns, so it waits only a few seconds.
    /// Fork: `locked`, from a watch off the wrist: the receipt stays unused, and the hub sends the
    /// alarm to the phone at once.
    static func sendReceipt(for userInfo: [AnyHashable: Any], locked: Bool = false) async {
        guard let token = userInfo["lfhubReceipt"] as? String, token.count == 32, token.allSatisfy(\.isHexDigit),
              let base = hubURL, let url = URL(string: "\(base)/v1/receipt/\(token)\(locked ? "/locked" : "")")
        else { return }
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.httpMethod = "POST"
        _ = try? await URLSession.shared.data(for: request)
    }
}
