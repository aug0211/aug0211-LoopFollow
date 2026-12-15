// LoopFollow
// LatestReading.swift

// Fork-only: the reading the Live Activity last showed, for LF Hub alarm notifications.

#if !os(watchOS)

    import Foundation

    /// The newest BG line, "69 → +5", and its treatment details, saved by the app on each
    /// reading and by the widget extension each time the Live Activity draws. LF Hub sends a repeating alarm again every minute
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

        /// Saves this reading, its line and its details, if it is the newest.
        static func save(_ s: GlucoseSnapshot) {
            guard s.glucose > 0 else { return }
            save(date: s.updatedAt, text: line(s), details: AlarmDetails.text(s))
        }

        /// Keeps the newer of this and the saved reading. A saved reading dated in the
        /// future is wrong and gives way, so it cannot hold back every later one.
        static func save(date: Date, text: String, details: String?) {
            let new = Saved(date: date.timeIntervalSince1970, text: text, details: details)
            if let saved = load(), saved == new
                || (saved.date > new.date && saved.date <= Date().timeIntervalSince1970 + 60)
            {
                return
            }
            if let data = try? JSONEncoder().encode(new) {
                LAAppGroupSettings.slimStore?.set(data, forKey: key)
            }
        }

        /// "102 → +3", as the Live Activity shows it.
        static func line(_ s: GlucoseSnapshot) -> String {
            "\(glucose(s)) \(arrow(s.trend)) \(delta(s))"
        }

        private static func glucose(_ s: GlucoseSnapshot) -> String {
            switch s.unit {
            case .mgdl: return String(Int(s.glucose.rounded()))
            case .mmol: return String(format: "%.1f", GlucoseConversion.toMmol(s.glucose))
            }
        }

        private static func delta(_ s: GlucoseSnapshot) -> String {
            switch s.unit {
            case .mgdl:
                let value = Int(s.delta.rounded())
                return value > 0 ? "+\(value)" : "\(value)"
            case .mmol:
                let mmol = GlucoseConversion.toMmol(s.delta)
                if abs(mmol) < 0.05 { return "0.0" }
                return (mmol > 0 ? "+" : "-") + String(format: "%.1f", abs(mmol))
            }
        }

        private static func arrow(_ trend: GlucoseSnapshot.Trend) -> String {
            switch trend {
            case .upFast: return "↑↑"
            case .up: return "↑"
            case .upSlight: return "↗"
            case .flat: return "→"
            case .downSlight: return "↘︎"
            case .down: return "↓"
            case .downFast: return "↓↓"
            case .unknown: return "–"
            }
        }

        static func load() -> Saved? {
            guard let data = LAAppGroupSettings.slimStore?.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(Saved.self, from: data)
        }
    }
#endif
