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
    /// Watch to iPhone: an alarm was snoozed or acknowledged on the watch, as "alarmID", "snooze" and "at",
    /// and "units", the snooze's length in the alarm's snooze units, for one of its own snoozes.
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

/// An alarm alert's own snoozes, the same on the iPhone, the Mac and the watch: its Default Snooze
/// and its Second Snooze, as "Snooze (15 min)" and "Snooze (30 min)", then Acknowledge. Each action's
/// identifier carries its length in the alarm's snooze units, as "lfhub.snooze.30", so the length
/// tapped is the length the iPhone, the watch and LoopFollow Hub apply.
enum AlarmSnoozeActions {
    private static let prefix = "lfhub.snooze."

    static func identifier(units: Int) -> String {
        prefix + String(units)
    }

    /// The length of a snooze action, in the alarm's snooze units; nil for any other action.
    static func units(_ identifier: String) -> Int? {
        guard identifier.hasPrefix(prefix), let units = Int(identifier.dropFirst(prefix.count)), units > 0
        else { return nil }
        return units
    }

    /// iPhone to watch, in the config: each alarm's snoozes, as JSON `[Entry]`.
    static let configKey = "hubAlarmSnoozes"

    /// One alarm's snoozes, longest last unless set otherwise.
    struct Entry: Codable, Equatable {
        var id: UUID
        var snoozes: [Snooze]
    }

    struct Snooze: Codable, Equatable {
        var units: Int
        var title: String
    }
}
