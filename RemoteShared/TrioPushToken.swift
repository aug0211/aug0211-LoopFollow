// LoopFollow
// TrioPushToken.swift

import Foundation

/// What Trio reports about its own push token in the Nightscout profile (`pushTokenStatus`,
/// `pushTokenCheckedAt`): Trio sends itself a silent push and writes down what Apple answered.
/// Older Trio builds report nothing, and so does a new one until its first check.
enum TrioPushToken {
    enum Status: Equatable {
        /// Apple accepted the token at Trio's last check.
        case ok
        /// Apple refused it: a remote command cannot arrive until Trio has a new one.
        case rejected
        /// Nothing reported, or a value this build does not know. Never read as rejected.
        case unknown

        init(_ reported: String?) {
            switch reported?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "ok": self = .ok
            case "rejected": self = .rejected
            default: self = .unknown
            }
        }
    }

    /// Whether the Remote screen warns before a command is sent. A send Apple accepted for this
    /// token after Trio's check is newer news than the check, so the warning goes until Trio
    /// reports again.
    static func warns(status: Status, checkedAt: Date?, acceptedAt: Date?) -> Bool {
        guard status == .rejected else { return false }
        guard let acceptedAt else { return true }
        guard let checkedAt else { return false }
        return acceptedAt <= checkedAt
    }

    /// The warning on the Remote screen.
    static func warning(checkedAt: Date?, now: Date = Date()) -> String {
        "Trio cannot receive remote commands right now. Apple rejected its push token\(checked(checkedAt, now: now)). "
            + "Trio is asking Apple for a new one. A command sent now will most likely not arrive."
    }

    /// The same on the watch, where there is less room.
    static func watchWarning(checkedAt: Date?, now: Date = Date()) -> String {
        "Trio can't receive commands right now. Apple rejected its push token\(checked(checkedAt, now: now)). Trio is getting a new one."
    }

    /// How long Trio's "ok" counts as news: it checks at least every 6 hours.
    static let recentCheck: TimeInterval = 7 * 3600

    /// What a send that failed on a stale token says. When Trio has reported the rejection itself:
    /// that it knows and is recovering. When Trio has lately found its token working: that Apple's
    /// push service is the one refusing it, with no call to open Trio. Otherwise `fallback`, which
    /// asks for Trio to be opened.
    static func failedSendMessage(status: Status, checkedAt: Date?, fallback: String, now: Date = Date()) -> String {
        switch status {
        case .rejected:
            return "Apple rejected Trio's push token, so nothing was sent. Trio already knows\(checked(checkedAt, now: now)) "
                + "and is asking Apple for a new token. Try again in a few minutes."
        case .ok:
            // A few minutes of grace for clocks that disagree.
            guard let checkedAt, (-300 ... recentCheck).contains(now.timeIntervalSince(checkedAt)) else { return fallback }
            return "Apple's push service refused Trio's push token, so nothing was sent. Trio reports the token as working\(checked(checkedAt, now: now)), "
                + "so the fault is most likely on Apple's side. Try again shortly, or send from another device."
        case .unknown:
            return fallback
        }
    }

    /// The line in Remote Settings.
    static func settingsLine(status: Status, checkedAt: Date?, now: Date = Date()) -> String {
        let state = switch status {
        case .ok: "Accepted by Apple"
        case .rejected: "Rejected by Apple"
        case .unknown: "Not reported by Trio"
        }
        return "Trio Push Token: \(state)\(status == .unknown ? "" : checked(checkedAt, now: now))"
    }

    /// " (checked 3:42 PM)", with the day when it was not today; nothing without a time.
    private static func checked(_ date: Date?, now: Date) -> String {
        guard let date else { return "" }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = Calendar.current.isDate(date, inSameDayAs: now) ? .none : .medium
        return " (checked \(formatter.string(from: date)))"
    }
}
