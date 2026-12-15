// LoopFollow
// LatestReading.swift

// Fork-only: the reading the Live Activity last showed, for LF Hub alarm notifications.

#if !os(watchOS)

    import Foundation

    /// The newest BG line the Live Activity showed, "69 → +5", and its treatment details, saved by the widget
    /// extension each time it draws. LF Hub sends a repeating alarm again every minute
    /// with the BG from when it fired; the notification service puts this line in its
    /// place, so each alert shows the current BG.
    enum LALatestReading {
        struct Saved: Codable, Equatable {
            /// The reading's time, seconds since 1970.
            let date: TimeInterval
            /// BG, arrow and delta, as an alarm's subtitle has them.
            let text: String
            /// IOB, COB, basal and override (`AlarmDetails`).
            var details: String?
        }

        private static let key = "la.latestReading"

        /// Keeps the newer of this and the saved reading.
        static func save(date: Date, text: String, details: String?) {
            let new = Saved(date: date.timeIntervalSince1970, text: text, details: details)
            if let saved = load(), saved == new || saved.date > new.date { return }
            if let data = try? JSONEncoder().encode(new) {
                LAAppGroupSettings.slimStore?.set(data, forKey: key)
            }
        }

        static func load() -> Saved? {
            guard let data = LAAppGroupSettings.slimStore?.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(Saved.self, from: data)
        }
    }
#endif
