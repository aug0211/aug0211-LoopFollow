// LoopFollow
// RecentTreatments.swift

import Foundation

/// A bolus or carb entry from the latest treatments download, kept with its Nightscout `_id` so a command screen can
/// show what arrived after it opened.
struct RecentTreatment: Equatable {
    enum Kind: Equatable {
        case bolus
        case automaticBolus
        case carbs

        /// Order among treatments at the same time.
        var rank: Int {
            switch self {
            case .bolus: return 0
            case .automaticBolus: return 1
            case .carbs: return 2
            }
        }
    }

    /// Lowercased 24-hex-digit Nightscout `_id`.
    let id: String
    let date: Date
    let kind: Kind
    /// Units for a bolus, grams for carbs.
    let amount: Double
}

enum RecentTreatments {
    /// How far back the list reaches, as far as Trio looks for treatments a command didn't know about.
    static let lookback: TimeInterval = 6 * 3600

    /// Boluses and carb entries from the last 6 hours that have a valid `_id`. A meal bolus gives both.
    static func parse(_ entries: [[String: AnyObject]], now: Date = Date()) -> [RecentTreatment] {
        let start = now.addingTimeInterval(-lookback)
        var list: [RecentTreatment] = []
        var seen = Set<String>()
        for entry in entries {
            guard let rawID = entry["_id"] as? String, rawID.count == 24, rawID.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  seen.insert(rawID.lowercased()).inserted,
                  let date = NightscoutUtils.treatmentDate(from: entry), date >= start
            else { continue }
            let id = rawID.lowercased()
            let eventType = entry["eventType"] as? String ?? ""
            if let insulin = number(entry["insulin"]), insulin > 0 {
                let automatic = eventType == "SMB" || (entry["automatic"] as? Bool) == true || (entry["isSMB"] as? Bool) == true
                list.append(RecentTreatment(id: id, date: date, kind: automatic ? .automaticBolus : .bolus, amount: insulin))
            }
            if let carbs = number(entry["carbs"]), carbs > 0, eventType != "Temporary Override", eventType != "Exercise" {
                list.append(RecentTreatment(id: id, date: date, kind: .carbs, amount: carbs))
            }
        }
        return list.sorted { $0.date != $1.date ? $0.date < $1.date : $0.kind.rank < $1.kind.rank }
    }

    /// Treatments whose `_id` is after `marker`, up to `through` when given. Nothing when there's no marker, since
    /// then nothing is known about what was seen.
    static func since(_ marker: String?, through: String? = nil, in list: [RecentTreatment]) -> [RecentTreatment] {
        guard let marker = marker?.lowercased() else { return [] }
        let limit = through?.lowercased()
        return list.filter { treatment in
            treatment.id > marker && (limit.map { treatment.id <= $0 } ?? true)
        }
    }

    /// "Automatic 1 U at 9:34 PM", "2 U at 9:31 PM", "30 g carbs at 9:40 PM".
    static func describe(_ treatment: RecentTreatment, time: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }) -> String {
        switch treatment.kind {
        case .bolus: return "\(InsulinFormatter.shared.string(treatment.amount)) U at \(time(treatment.date))"
        case .automaticBolus: return "Automatic \(InsulinFormatter.shared.string(treatment.amount)) U at \(time(treatment.date))"
        case .carbs: return "\(Int(treatment.amount.rounded())) g carbs at \(time(treatment.date))"
        }
    }

    /// The note a confirmation starts with when treatments arrived after the screen opened, or nil.
    static func note(_ treatments: [RecentTreatment], iob: String) -> String? {
        guard !treatments.isEmpty else { return nil }
        var lines = ["New since you opened this screen:"]
        lines += treatments.prefix(6).map { "• " + describe($0) }
        if treatments.count > 6 { lines.append("• and \(treatments.count - 6) more") }
        if iob != "--", !iob.isEmpty { lines.append("IOB is now \(iob) U.") }
        return lines.joined(separator: "\n") + "\n\n"
    }

    private static func number(_ value: AnyObject?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }
}

extension RemoteCommandOrigin {
    /// Boluses and carbs from the latest download that arrived after this phone screen opened. Watch commands and
    /// screens without a marker of the current site have none.
    func newTreatments(
        current: String? = Observable.shared.treatmentsKnownThroughID.value,
        currentSite: MainViewController.TreatmentsSite = .current,
        list: [RecentTreatment] = Observable.shared.recentTreatments.value
    ) -> [RecentTreatment] {
        guard case let .phone(opened, site) = self, site == currentSite else { return [] }
        return RecentTreatments.since(opened, through: current, in: list)
    }

    /// The note for a confirmation, or nil when nothing new arrived.
    var newTreatmentsNote: String? {
        RecentTreatments.note(newTreatments(), iob: Observable.shared.iobText.value)
    }

    /// After a confirmation showed what arrived since the screen opened, the command counts it as seen: the phone
    /// origin moves to `marker`, the newest treatment the confirmation listed.
    func caughtUp(to marker: String?, site currentSite: MainViewController.TreatmentsSite = .current) -> RemoteCommandOrigin {
        guard let marker, case let .phone(_, site) = self, site == currentSite else { return self }
        return .phone(screenOpenedWith: marker, site: site)
    }
}
