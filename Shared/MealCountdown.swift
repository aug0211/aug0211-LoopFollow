// LoopFollow
// MealCountdown.swift

// Fork-only. Compiled into every target; what reads the Live Activity settings is iOS only.

import Foundation

/// The meal reminder this iPhone shows counting down beside the BG: in the Standard Live
/// Activity card, in the Dynamic Island, on Home's graph and above the tabs. When it rings
/// it reads Time to eat, until its alarm is answered or `eatNowFor` has passed.
///
/// It travels in the Live Activity's content state (`meal`) and, for LF Hub, in the client
/// setting `lfMealReminder`, so the hub's updates show it too. Both write `dueAt` as seconds
/// since 1970, the way the hub sends it.
struct MealCountdown: Codable, Hashable {
    /// The command id of the meal or bolus the reminder is for.
    let id: String
    /// When it rings.
    let dueAt: Date
    let carbs: Double
    let bolus: Double

    /// How long it reads Time to eat once it rings, unless its alarm is answered sooner.
    static let eatNowFor: TimeInterval = 10 * 60

    /// The client setting that tells LF Hub, which puts it in the card's content state.
    static let clientSettingKey = "lfMealReminder"

    enum Phase: Equatable {
        /// Counting down to `dueAt`.
        case counting
        /// Rung: Time to eat.
        case due
    }

    init(id: String, dueAt: Date, carbs: Double, bolus: Double) {
        self.id = id
        self.dueAt = dueAt
        self.carbs = carbs
        self.bolus = bolus
    }

    /// The countdown of a confirmed reminder that did not end and was not hidden or answered here.
    init?(record: MealReminderRecord) {
        guard record.endedAt == nil, record.answeredAt == nil, record.hiddenAt == nil,
              let dueAt = record.fireDate
        else { return nil }
        self.init(id: record.commandID, dueAt: dueAt, carbs: record.carbs, bolus: record.bolus)
    }

    /// Nil once Time to eat is over.
    func phase(at now: Date = Date()) -> Phase? {
        if now < dueAt { return .counting }
        return now < dueAt.addingTimeInterval(Self.eatNowFor) ? .due : nil
    }

    /// When it next reads differently: when it rings, then when Time to eat ends.
    func nextChange(after now: Date) -> Date? {
        let end = dueAt.addingTimeInterval(Self.eatNowFor)
        if now < dueAt { return dueAt }
        return now < end ? end : nil
    }

    /// "45 g · 2.40 U", leaving out a part that is zero.
    var summary: String { MealReminder.summary(carbs: carbs, bolus: bolus) }

    // MARK: - Which one shows

    /// The reminder to show of `records`: the soonest of those counting down, so a new meal's
    /// countdown is not hidden behind an older Time to eat; else the newest that has rung.
    static func current(records: [MealReminderRecord], now: Date = Date()) -> MealCountdown? {
        current(of: records.compactMap(MealCountdown.init(record:)), now: now)
    }

    /// The one to show of several, by the same rule.
    static func current(of showing: [MealCountdown], now: Date = Date()) -> MealCountdown? {
        let counting = showing.filter { $0.phase(at: now) == .counting }
        if let soonest = counting.min(by: { $0.dueAt < $1.dueAt }) { return soonest }
        let due = showing.filter { $0.phase(at: now) == .due }
        return due.max { $0.dueAt < $1.dueAt }
    }

    /// The reminder to show, from the reminders in the App Group.
    static func current(now: Date = Date()) -> MealCountdown? {
        current(records: MealReminderStore.load(now: now), now: now)
    }

    /// What a Live Activity shows for the `meal` its update carries; the soonest of these shows.
    ///
    /// What this device set counts as the App Group has it, since the app and its notification
    /// service extension both keep it there: a reminder the extension started while the app was
    /// not running shows with the next update.
    ///
    /// What another device set counts only as the update carries it. LF Hub knows when such a
    /// reminder was withdrawn; this device may not have heard, with LoopFollow closed, and would
    /// go on counting it down from the App Group.
    ///
    /// Either way, one this device knows ended, or hid or answered, does not show.
    static func shown(_ carried: MealCountdown?, now: Date = Date()) -> MealCountdown? {
        shown(carried, records: MealReminderStore.load(now: now), now: now)
    }

    static func shown(_ carried: MealCountdown?, records: [MealReminderRecord], now: Date) -> MealCountdown? {
        var showing = records.filter { !$0.isShared }.compactMap(MealCountdown.init(record:))
        if let carried {
            if let known = records.first(where: { $0.commandID == carried.id }) {
                // Another device's, not hidden, answered or ended here. This device's own is counted above.
                if known.isShared, MealCountdown(record: known) != nil { showing.append(carried) }
            } else {
                showing.append(carried)
            }
        }
        return current(of: showing, now: now)
    }

    // MARK: - LF Hub

    /// The countdown as the hub's JSON has it.
    var jsonObject: [String: Any] {
        ["id": id, "dueAt": dueAt.timeIntervalSince1970, "carbs": carbs, "bolus": bolus]
    }

    /// For HubClient.currentClientSettings(): the reminder to show, when there is one.
    static func addClientSetting(to settings: inout [String: Any]) {
        if let meal = current() { settings[clientSettingKey] = meal.jsonObject }
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case id, dueAt, carbs, bolus
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        dueAt = try Date(timeIntervalSince1970: container.decode(Double.self, forKey: .dueAt))
        carbs = try container.decodeIfPresent(Double.self, forKey: .carbs) ?? 0
        bolus = try container.decodeIfPresent(Double.self, forKey: .bolus) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(dueAt.timeIntervalSince1970, forKey: .dueAt)
        try container.encode(carbs, forKey: .carbs)
        try container.encode(bolus, forKey: .bolus)
    }
}

#if !os(watchOS)
    extension MealCountdown {
        /// Where the app keeps, for its notification service extension, whether the Live Activity is on.
        private static let liveActivityOnKey = "mealReminder.liveActivityOn"

        /// Notes whether the Live Activity is on, for `onBGCard` in the notification service extension.
        static func noteLiveActivity(on: Bool) {
            LAAppGroupSettings.slimStore?.set(on, forKey: liveActivityOnKey)
        }

        /// Whether the BG card shows the countdown: the Live Activity is on in the Standard style.
        /// Then the reminder rings as a plain alarm at its time, without AlarmKit's own countdown
        /// card. The Slim style keeps that card.
        static var onBGCard: Bool {
            LAAppGroupSettings.slimStore?.bool(forKey: liveActivityOnKey) == true && LAAppGroupSettings.style().usesStandardCard
        }
    }
#endif

#if os(iOS) // Mac Catalyst, and the iPhone build's widget on a Mac
    extension MealCountdown {
        /// Fork: on a Mac, the meal reminder the iPhone that claimed it counts down on its card, for
        /// the Mac's BG widget (LACardLook).
        private static let macCardKey = "la.mac.meal"

        /// Keeps it, or forgets it with nil. True when it changed (an expired one kept again is no change).
        static func keepForMacCard(_ meal: MealCountdown?) -> Bool {
            let kept = LAAppGroupSettings.slimStore?.data(forKey: macCardKey)
                .flatMap { try? JSONDecoder().decode(MealCountdown.self, from: $0) }
            guard meal != kept else { return false }
            if let meal, let data = try? JSONEncoder().encode(meal) {
                LAAppGroupSettings.slimStore?.set(data, forKey: macCardKey)
            } else {
                LAAppGroupSettings.slimStore?.removeObject(forKey: macCardKey)
            }
            return true
        }

        /// The reminder the Mac's BG widget counts down, while it counts or says Eat now.
        static func forMacCard(now: Date = Date()) -> MealCountdown? {
            guard let data = LAAppGroupSettings.slimStore?.data(forKey: macCardKey),
                  let meal = try? JSONDecoder().decode(MealCountdown.self, from: data),
                  meal.phase(at: now) != nil
            else { return nil }
            return meal
        }
    }
#endif
