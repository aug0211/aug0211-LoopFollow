// LoopFollow
// HubAlarmSubtitle.swift

// Fork-only: LF Hub alarms alert once per reading, each time with the current BG.

import Foundation
import UserNotifications

/// LF Hub sends a repeating alarm again every minute with the subtitle it had when it
/// fired, "61 → +1", and stops once a new reading clears the alarm. Here each delivery
/// shows the newest reading the Live Activity has (`LALatestReading`) once that reading
/// is at least as new as the alarm, with its IOB, COB, basal and override, and only a delivery that
/// follows a new reading alerts; the others go quietly to Notification Center, where
/// the hub's collapse ID keeps one notification per alarm.
enum HubAlarmSubtitle {
    /// A delivery this soon after the last one of the same alarm is a repeat of it.
    private static let repeatGap: TimeInterval = 3 * 60
    /// A reading this much older than the alarm's first delivery came before the one
    /// it fired on, as readings are 5 minutes apart.
    private static let earlierReading: TimeInterval = 4 * 60
    /// The Live Activity's reading counts as current within this; past it, as while the
    /// Live Activity is off, a repeat alerts every `readingInterval` instead.
    private static let freshReading: TimeInterval = 10 * 60
    private static let readingInterval: TimeInterval = 5 * 60 - 30

    private struct Episode: Codable {
        let alarmID: UUID
        let firstDelivery: TimeInterval
        let lastDelivery: TimeInterval
        /// The newest reading an alert of this run was for; the first delivery's time
        /// until a newer reading alerts.
        let alertedReading: TimeInterval
        let alertedAt: TimeInterval
        /// A new title, as when a low alarm turns urgent, alerts too.
        let title: String
    }

    private static let episodeKey = "nse.hubAlarmEpisode"

    /// Sets the subtitle and details, and returns whether this delivery alerts.
    static func refresh(_ content: UNMutableNotificationContent, alarmID: UUID, now: Date = Date()) -> Bool {
        let time = now.timeIntervalSince1970
        let latest = LALatestReading.load()
        let previous = episode(alarmID, now: time)
        let firstDelivery = previous?.firstDelivery ?? time

        // A first delivery or a new title alerts; a reading from before it does not again.
        var alerts = true
        var alertedReading = time
        var alertedAt = time
        if let previous, previous.title == content.title {
            alertedReading = previous.alertedReading
            alertedAt = previous.alertedAt
            if let latest, latest.date > time - freshReading {
                alerts = latest.date > alertedReading
                if alerts { alertedReading = latest.date }
            } else {
                alerts = time - alertedAt >= readingInterval
            }
            if alerts { alertedAt = time }
        }
        save(Episode(alarmID: alarmID, firstDelivery: firstDelivery, lastDelivery: time,
                     alertedReading: alertedReading, alertedAt: alertedAt, title: content.title))

        var details: String?
        if let latest, latest.date > firstDelivery - earlierReading {
            content.subtitle = latest.text
            details = latest.details
        }
        if let body = AlarmDetails.body(details, adding: content.body) {
            content.body = body
        }
        return alerts
    }

    /// The saved run of this alarm, while its deliveries keep coming.
    private static func episode(_ alarmID: UUID, now: TimeInterval) -> Episode? {
        guard let data = LAAppGroupSettings.slimStore?.data(forKey: episodeKey),
              let saved = try? JSONDecoder().decode(Episode.self, from: data),
              saved.alarmID == alarmID, now - saved.lastDelivery < repeatGap
        else { return nil }
        return saved
    }

    private static func save(_ episode: Episode) {
        if let data = try? JSONEncoder().encode(episode) {
            LAAppGroupSettings.slimStore?.set(data, forKey: episodeKey)
        }
    }
}
