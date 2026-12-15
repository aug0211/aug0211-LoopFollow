// LoopFollow
// BGWords.swift

// Fork-only: an alarm's BG in words, "BG low, slightly increasing".

#if !os(watchOS)

    import Foundation

    /// Puts an alarm's BG line, "61 ↗ +3", into words: its level and the trend arrow's
    /// rate of change. Below 55 very low, below 70 low, 70 to 180 in range, above 180
    /// high, above 250 very high.
    enum BGWords {
        static let veryLowBelow = 55.0
        static let lowBelow = GlucoseThresholds.tirLow
        static let highAbove = GlucoseThresholds.tirHigh
        static let veryHighAbove = GlucoseThresholds.veryHigh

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
            if mgdl < veryLowBelow { return "very low" }
            if mgdl < lowBelow { return "low" }
            if mgdl > veryHighAbove { return "very high" }
            if mgdl > highAbove { return "high" }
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
