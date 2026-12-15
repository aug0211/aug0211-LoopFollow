// LoopFollow
// HubAlarmSubtitle.swift

// Fork-only: LF Hub alarms show the current BG and treatments.

import Foundation
import UserNotifications

/// LF Hub sends a repeating alarm again every minute with the subtitle it had when it
/// fired, "61 → +1", and stops once a new reading clears the alarm. Here each delivery
/// shows the newest reading LoopFollow saved (`LALatestReading`), once that reading is
/// at least as new as the alarm, with its IOB, COB, basal and override. It never
/// changes whether or how a delivery alerts.
enum HubAlarmSubtitle {
    /// A delivery this soon after the last one of the same alarm is a repeat of it.
    private static let repeatGap: TimeInterval = 3 * 60
    /// A reading this much older than the alarm's first delivery came before the one
    /// it fired on, as readings are 5 minutes apart.
    private static let earlierReading: TimeInterval = 4 * 60

    private struct Episode: Codable {
        let alarmID: UUID
        let firstDelivery: TimeInterval
        let lastDelivery: TimeInterval
    }

    private static let episodeKey = "nse.hubAlarmEpisode"

    /// Sets the subtitle and details from the saved reading, and returns a line for the log.
    static func refresh(_ content: UNMutableNotificationContent, alarmID: UUID, now: Date = Date()) -> String {
        let time = now.timeIntervalSince1970
        let firstDelivery = recordDelivery(alarmID, now: time)
        let since = Int(time - firstDelivery)
        guard let latest = LALatestReading.load() else {
            return "first sent \(since)s ago; no saved reading, the hub's BG kept"
        }
        let age = Int(time - latest.date)
        guard latest.date > firstDelivery - earlierReading else {
            return "first sent \(since)s ago; saved reading \(age)s old, older than the alarm, the hub's BG kept"
        }
        content.subtitle = latest.text
        if let body = AlarmDetails.body(latest.details, adding: content.body) {
            content.body = body
        }
        return "first sent \(since)s ago; BG from the saved reading, \(age)s old"
    }

    /// When this alarm was first delivered in its current run of repeats.
    private static func recordDelivery(_ alarmID: UUID, now: TimeInterval) -> TimeInterval {
        let defaults = LAAppGroupSettings.slimStore
        var first = now
        if let data = defaults?.data(forKey: episodeKey),
           let saved = try? JSONDecoder().decode(Episode.self, from: data),
           saved.alarmID == alarmID, now - saved.lastDelivery < repeatGap
        {
            first = saved.firstDelivery
        }
        let episode = Episode(alarmID: alarmID, firstDelivery: first, lastDelivery: now)
        if let data = try? JSONEncoder().encode(episode) { defaults?.set(data, forKey: episodeKey) }
        return first
    }
}
