// LoopFollow
// BGWords.swift

// Fork-only: an alarm's BG in words, "BG low, slightly increasing".

#if !os(watchOS)

    import Foundation

    /// Puts an alarm's BG line, "61 ↗ +3", into words: its level against the low and
    /// high lines and the trend arrow's rate of change.
    enum BGWords {
        /// At or below this, BG is very low.
        static let veryLowMgdl = 55.0

        /// "BG low, slightly increasing", or nil when the line has no BG.
        static func describe(subtitle: String) -> String? {
            let parts = subtitle.split(separator: " ").map(String.init)
            guard let first = parts.first, let mgdl = mgdlValue(first) else { return nil }
            let level = levelWords(mgdl)
            guard let trend = parts.dropFirst().compactMap(trendWords).first else { return "BG \(level)" }
            return "BG \(level), \(trend)"
        }

        /// The words, with any body on the line below them.
        static func body(subtitle: String, adding body: String?) -> String? {
            guard let words = describe(subtitle: subtitle) else { return body }
            guard let body, !body.isEmpty else { return words }
            return words + "\n" + body
        }

        private static func levelWords(_ mgdl: Double) -> String {
            let lines = LAAppGroupSettings.thresholdsMgdl()
            if mgdl <= veryLowMgdl { return "very low" }
            if mgdl < lines.low { return "low" }
            if mgdl >= GlucoseThresholds.veryHigh { return "very high" }
            if mgdl > lines.high { return "high" }
            return "in range"
        }

        /// mg/dL from the displayed BG: "LOW", "HIGH", "61", or mmol/L such as "3.4".
        private static func mgdlValue(_ text: String) -> Double? {
            if text == "LOW" { return 39 }
            if text == "HIGH" { return 400 }
            let number = text.replacingOccurrences(of: ",", with: ".")
            guard let value = Double(number) else { return nil }
            return number.contains(".") ? value * GlucoseConversion.mmolToMgDl : value
        }

        private static func trendWords(_ arrow: String) -> String? {
            switch arrow.replacingOccurrences(of: "\u{FE0E}", with: "").replacingOccurrences(of: "\u{FE0F}", with: "") {
            case "↑↑", "⇈": "increasing rapidly"
            case "↑": "increasing"
            case "↗": "slightly increasing"
            case "→": "steady"
            case "↘": "slightly decreasing"
            case "↓": "decreasing"
            case "↓↓", "⇊": "decreasing rapidly"
            default: nil
            }
        }
    }
#endif
