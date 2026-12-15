// LoopFollow
// WatchHubMessage.swift

import Foundation

/// What the iPhone and the watch send each other for the watch's own LoopFollow Hub device.
enum WatchHubMessage {
    /// Watch to iPhone: make an invite for the watch to join the iPhone's hub with.
    static let inviteRequest = "hubInviteRequest"
    /// iPhone to watch: the invite, as "hubURL" and "code", or "error" in words.
    static let invite = "hubInvite"
    /// Watch to iPhone: the watch's device at the hub, as "deviceID" and "hubURL"; empty once it left.
    static let watchDevice = "hubWatchDevice"
    /// Watch to iPhone: an alarm was snoozed or acknowledged on the watch, as "alarmID", "snooze" and "at".
    static let alarmHandled = "hubAlarmHandled"
    /// The hub feature that sends a phone's alarms to the watch the phone names.
    static let hubFeature = "watchLink"
    /// The hub feature with which a phone of any role invites its watch, and the watch pushes with
    /// its iPhone app's APN key.
    static let inviteFeature = "watchInvite"

    /// Whether two hub addresses are the same hub: the same address apart from case and
    /// surrounding space and slashes.
    static func sameHub(_ lhs: String, _ rhs: String) -> Bool {
        normalized(lhs) == normalized(rhs)
    }

    private static func normalized(_ url: String) -> String {
        url.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
    }
}
