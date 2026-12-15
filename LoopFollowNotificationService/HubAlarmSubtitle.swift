// LoopFollow
// HubAlarmSubtitle.swift

// Fork-only: the current BG in every delivery of an LF Hub alarm.

import Foundation
import UserNotifications

/// LF Hub sends a repeating alarm again every minute with the subtitle it had when it
/// fired, "61 → +1". Each delivery shows the newest reading the Live Activity has
/// (`LALatestReading`) instead, once that reading is at least as new as the alarm.
/// The hub stops sending once the alarm's condition clears on a new reading.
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

    /// Also puts the BG in words above the body, "BG low, slightly increasing".
    static func refresh(_ content: UNMutableNotificationContent, alarmID: UUID, now: Date = Date()) {
        let firstDelivery = recordDelivery(alarmID, now: now.timeIntervalSince1970)
        if let latest = LALatestReading.load(), latest.date > firstDelivery - earlierReading {
            content.subtitle = latest.text
        }
        if let body = BGWords.body(subtitle: content.subtitle, adding: content.body) {
            content.body = body
        }
    }

    /// When this alarm's run of deliveries began.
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
