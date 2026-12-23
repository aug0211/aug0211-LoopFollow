// LoopFollow
// MealReminderHubReport.swift

// Fork-only. Compiled into the app and into LoopFollowNotificationService.

import Foundation

/// Tells LF Hub of this device's meal reminders from where the device key cannot be read: the
/// notification service extension, when Trio confirms a meal while LoopFollow is closed, and
/// the alarm's stop button. The hub then shows the reminder on every device at once, without
/// waiting for LoopFollow to be opened here.
///
/// The app keeps the device's meal token in the App Group while it is connected to a hub. The
/// token reports the three lists of `MealReminderSharing` (PUT /v1/device/meals) and does
/// nothing else. The app itself sends the same lists with its client settings.
enum MealReminderHubReport {
    private static let tokenKey = "lfhubMealToken"
    private static let tokenHubKey = "lfhubMealTokenHub"
    private static let tokenHeader = "X-LFHub-Meal"
    /// The extension shows Trio's reply once this is sent, so it does not wait long for the hub.
    private static let timeout: TimeInterval = 5

    private static var defaults: UserDefaults? { UserDefaults(suiteName: AppGroupID.current()) }

    /// Keeps the token the hub at `hubURL` gave this device.
    static func keep(token: String, hubURL: String) {
        defaults?.set(token, forKey: tokenKey)
        defaults?.set(hubURL, forKey: tokenHubKey)
    }

    /// Whether a token for the hub at `hubURL` is kept.
    static func hasToken(for hubURL: String) -> Bool {
        defaults?.string(forKey: tokenHubKey) == hubURL && !(defaults?.string(forKey: tokenKey) ?? "").isEmpty
    }

    /// Sends the device's lists as they are now. How it went, for the log.
    @discardableResult
    static func send() async -> String {
        guard let defaults, let hubURL = defaults.string(forKey: HubAppGroup.hubURLKey), !hubURL.isEmpty else {
            return "not shared: not connected to LF Hub"
        }
        guard let token = defaults.string(forKey: tokenKey), !token.isEmpty,
              defaults.string(forKey: tokenHubKey) == hubURL,
              let url = URL(string: "\(hubURL)/v1/device/meals")
        else { return "not shared yet: LoopFollow has not taken its meal token from LF Hub" }

        let lists = MealReminderSharing.lists(records: MealReminderStore.load())
        guard JSONSerialization.isValidJSONObject(lists),
              let body = try? JSONSerialization.data(withJSONObject: lists)
        else { return "not shared: the lists could not be written" }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: tokenHeader)
        request.httpBody = body
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200 ..< 300).contains(code) ? "shared with LF Hub" : "not shared: LF Hub answered \(code)"
        } catch {
            return "not shared: \(error.localizedDescription)"
        }
    }
}
