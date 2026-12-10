// LoopFollow
// WatchProfileSource.swift

import Foundation

/// Loads Trio's profiles from Nightscout on the watch, so the watch can check and send profile commands without
/// the iPhone.
enum WatchProfileSource {
    /// The newest profile document, read the way the iPhone reads it. Completes on the main queue, with nil when it
    /// can not be loaded.
    static func fetch(config: WatchConfig, completion: @escaping (NSProfile?) -> Void) {
        var components = URLComponents(string: config.nsURL)
        components?.path = "/api/v1/profile.json"
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var queryItems = [
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "find[startDate][$lte]", value: formatter.string(from: Date().addingTimeInterval(60))),
        ]
        if !config.nsToken.isEmpty {
            queryItems.append(URLQueryItem(name: "token", value: config.nsToken))
        }
        components?.queryItems = queryItems
        guard let url = components?.url else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, response, _ in
            var profile: NSProfile?
            if let data, (response as? HTTPURLResponse)?.statusCode == 200 {
                profile = (try? JSONDecoder().decode([NSProfile].self, from: data))?.first
            }
            DispatchQueue.main.async { completion(profile) }
        }.resume()
    }

    /// The profile list entry for a document, as the iPhone would build it for Trio.
    static func entry(for document: NSProfile) -> [String: Any]? {
        WatchProfileEntry.make(
            remote: .trio,
            set: TherapyProfileSet(document),
            commands: ProfileRemote.trio.acceptedCommands(profileDocument: document.remoteCommands ?? [], loopDeviceStatus: [])
        )
    }

    /// Shows the profiles of `document` on the watch, unless the ones shown are from a newer upload.
    static func show(_ document: NSProfile) {
        guard let entry = entry(for: document) else { return }
        WatchSessionManager.shared.updateTherapyProfiles(entry)
    }

    /// Loads the newest profiles when the watch sends Trio commands itself.
    static func refreshIfDirect() {
        guard let config = WatchSessionManager.shared.config, WatchRemoteService.canSendTrioProfileCommands(config: config) else { return }
        fetch(config: config) { document in
            if let document { show(document) }
        }
    }
}
