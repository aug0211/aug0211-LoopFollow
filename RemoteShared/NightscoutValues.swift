// LoopFollow
// NightscoutValues.swift

import Foundation

/// Nightscout values read, and numbers written, the same way on the phone and the watch.
enum NightscoutValues {
    /// A Nightscout date such as `2024-05-01T08:00:00.000Z` or `2024-05-01T08:00:00+02:00`. The offset and fractional
    /// seconds are dropped and the rest is read as UTC, as the phone always has.
    static func date(_ rawString: String) -> Date? {
        var text = rawString
        if text.hasSuffix("Z") {
            text = String(text.dropLast())
        } else if let offset = text.range(of: "[\\+\\-]\\d{2}:\\d{2}$", options: .regularExpression) {
            text.removeSubrange(offset)
        }
        text = text.replacingOccurrences(of: "\\.\\d+", with: "", options: .regularExpression)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = TimeZone(abbreviation: "UTC")
        return formatter.date(from: text)
    }

    /// A Nightscout `timezone` value, also in the `ETC/GMT+1` spelling some uploaders use.
    static func timeZone(identifier: String) -> TimeZone {
        if let zone = TimeZone(identifier: identifier) ?? TimeZone(identifier: identifier.replacingOccurrences(of: "ETC/", with: "Etc/")) {
            return zone
        }
        let parts = identifier.uppercased().components(separatedBy: "GMT")
        if parts.count > 1, let hours = Int(parts[1]), let zone = TimeZone(secondsFromGMT: -hours * 3600) {
            return zone
        }
        return .current
    }

    /// A number in the user's locale.
    static func number(_ value: Double, maxFractionDigits: Int = 1, minFractionDigits: Int = 0) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = maxFractionDigits
        formatter.minimumFractionDigits = minFractionDigits
        formatter.locale = Locale.current
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
