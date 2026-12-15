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
        } else if let match = offsetPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let offset = Range(match.range, in: text)
        {
            text.removeSubrange(offset)
        }
        text = fractionPattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        return dateFormatter.date(from: text)
    }

    // Made once: a date is read for every entry and treatment a fetch returns. The patterns
    // are immutable, and a date formatter is safe to share between threads.
    private static let offsetPattern = try! NSRegularExpression(pattern: "[\\+\\-]\\d{2}:\\d{2}$")
    private static let fractionPattern = try! NSRegularExpression(pattern: "\\.\\d+")
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = TimeZone(abbreviation: "UTC")
        return formatter
    }()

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
        NumberFormatters.shared.string(value, maxFractionDigits: maxFractionDigits, minFractionDigits: minFractionDigits)
    }
}

/// One number formatter per number of digits and locale, made again when the user changes
/// region settings. Numbers are formatted under the lock, so each formatter is used by one
/// thread at a time.
private final class NumberFormatters: @unchecked Sendable {
    static let shared = NumberFormatters()

    private let lock = NSLock()
    private var formatters: [String: NumberFormatter] = [:]

    private init() {
        // Lives as long as the app, so the observer is never removed.
        _ = NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.removeAll()
        }
    }

    func string(_ value: Double, maxFractionDigits: Int, minFractionDigits: Int) -> String {
        let locale = Locale.current
        let key = "\(maxFractionDigits) \(minFractionDigits) \(locale.identifier)"
        lock.lock()
        defer { lock.unlock() }
        let formatter: NumberFormatter
        if let made = formatters[key] {
            formatter = made
        } else {
            formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = maxFractionDigits
            formatter.minimumFractionDigits = minFractionDigits
            formatter.locale = locale
            formatters[key] = formatter
        }
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private func removeAll() {
        lock.lock()
        formatters.removeAll()
        lock.unlock()
    }
}
