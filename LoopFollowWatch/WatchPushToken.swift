// LoopFollow
// WatchPushToken.swift

import Foundation

/// This watch's push address. Trio replies to the commands the watch sends there as well as
/// to the iPhone, so its replies, and the meal reminders they start, reach the watch when the
/// iPhone is not with it.
enum WatchPushToken {
    private static let key = "watchPushToken"

    static var current: String? {
        guard let token = UserDefaults.standard.string(forKey: key), !token.isEmpty else { return nil }
        return token
    }

    static func save(_ deviceToken: Data) {
        UserDefaults.standard.set(deviceToken.map { String(format: "%02x", $0) }.joined(), forKey: key)
    }
}
