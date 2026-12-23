// LoopFollow
// MealReminderSharing.swift

// Fork-only. Compiled into every target.

import Foundation

/// A meal reminder as LF Hub shares it between the patient's devices: one set on any device
/// shows on all of them.
struct SharedMeal: Equatable, Sendable {
    /// The command id of the meal or bolus the reminder is for.
    let id: String
    /// When it rings.
    let dueAt: Date
    let carbs: Double
    let bolus: Double
    /// The name of whoever set it, as LF Hub names its users.
    let by: String

    var countdown: MealCountdown { MealCountdown(id: id, dueAt: dueAt, carbs: carbs, bolus: bolus) }

    /// The reminders in the hub's bundle part "meals" or the answer of GET /v1/meals, both
    /// `{"meals": [{"id", "dueAt" (Unix seconds), "carbs", "bolus", "by"}]}`. Nil when the data
    /// is neither, so nothing is concluded from it.
    static func list(from data: Data) -> [SharedMeal]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let listed = root["meals"] as? [[String: Any]]
        else { return nil }
        var meals: [SharedMeal] = []
        for entry in listed {
            guard let id = entry["id"] as? String, !id.isEmpty,
                  let dueAt = (entry["dueAt"] as? NSNumber)?.doubleValue, dueAt > 0
            else { continue }
            let carbs = amount(entry["carbs"], atMost: MealReminder.maxShownCarbs)
            let bolus = amount(entry["bolus"], atMost: MealReminder.maxShownBolus)
            let by = entry["by"] as? String ?? ""
            meals.append(SharedMeal(id: id, dueAt: Date(timeIntervalSince1970: dueAt), carbs: carbs, bolus: bolus, by: by))
        }
        return meals
    }

    /// An amount the hub lists, kept to what a meal can have.
    private static func amount(_ value: Any?, atMost limit: Double) -> Double {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite else { return 0 }
        return min(max(number, 0), limit)
    }
}

extension MealCountdown {
    /// The reminder a device shows that keeps only its own reminders and reads LF Hub's list
    /// beside them, as the watch does. One the device knows itself shows as the device has it,
    /// also once it was cancelled there or rang out. One it only waits on, for a reply from Trio
    /// that may never reach it, shows as the hub lists it: another device heard the reply.
    static func current(records: [MealReminderRecord], hubMeals: [SharedMeal], now: Date) -> MealCountdown? {
        var showing = records.compactMap(MealCountdown.init(record:))
        for meal in hubMeals where !records.contains(where: { $0.commandID == meal.id && !$0.isWaiting }) {
            showing.append(meal.countdown)
        }
        return current(of: showing, now: now)
    }
}

/// What a device tells LF Hub of its meal reminders, and what it takes from the hub's list.
///
/// Each device controls only itself. It lists the reminders it set once Trio confirmed them, for
/// the hub to show on every device; the ids of those it hid or answered, which it no longer
/// shows while the others do; and the ids of other devices' reminders it rings its own alarm
/// for, so the hub tells it when one of those is withdrawn. Nobody ends a reminder for the
/// others: it ends for all when Trio reports a failure, when the device that set it sets a newer
/// one, or ten minutes after it is due.
enum MealReminderSharing {
    /// The client setting that lists the reminders this device set.
    static let setKey = "lfMealsSet"
    /// The client setting that lists the ids of the reminders this device hid or answered.
    static let hiddenKey = "lfMealsHidden"
    /// The client setting that lists the ids of others' reminders this device rings its alarm for.
    static let alarmsKey = "lfMealAlarms"

    /// The three lists, as the hub's JSON has them. All three always, also when empty: a device
    /// that lists them is one that shares.
    static func lists(records: [MealReminderRecord], now: Date = Date()) -> [String: Any] {
        var set: [[String: Any]] = []
        var hidden: [String] = []
        var alarms: [String] = []
        let live = records.sorted { ($0.fireDate ?? $0.sentAt, $0.commandID) < ($1.fireDate ?? $1.sentAt, $1.commandID) }
        for record in live {
            guard record.endedAt == nil, let fireDate = record.fireDate,
                  now < fireDate.addingTimeInterval(MealCountdown.eatNowFor)
            else { continue }
            if record.setBy == nil {
                set.append(["id": record.commandID, "dueAt": fireDate.timeIntervalSince1970,
                            "carbs": record.carbs, "bolus": record.bolus])
            }
            if record.hiddenAt != nil || record.answeredAt != nil {
                hidden.append(record.commandID)
            } else if record.setBy != nil, record.alarmOn == true, fireDate > now {
                alarms.append(record.commandID)
            }
        }
        return [setKey: set, hiddenKey: hidden, alarmsKey: alarms]
    }

    /// For HubClient.currentClientSettings(): the three lists, from the reminders in the App Group.
    static func addClientSettings(to settings: inout [String: Any]) {
        for (key, list) in lists(records: MealReminderStore.load()) {
            settings[key] = list
        }
    }

    /// Brings the reminders other devices set in line with the hub's list. One newly listed is
    /// added, to show here with no alarm; one this device set is left as it is. One no longer
    /// listed before its time is over was withdrawn and ends here too. Returns the withdrawn
    /// ones this device still had an alarm to ring for, for the caller to stop.
    static func merge(_ shared: [SharedMeal], into records: inout [MealReminderRecord], now: Date) -> [MealReminderRecord] {
        for meal in shared {
            let minutes = MealReminder.minutes(inCommandID: meal.id) ?? 0
            let confirmedAt = meal.dueAt.addingTimeInterval(-TimeInterval(minutes * 60))
            guard let index = records.firstIndex(where: { $0.commandID == meal.id }) else {
                var record = MealReminderRecord(commandID: meal.id, commandType: "meal", minutes: minutes,
                                                carbs: meal.carbs, bolus: meal.bolus, sentAt: confirmedAt)
                record.confirmedAt = confirmedAt
                record.setBy = meal.by
                records.append(record)
                continue
            }
            // One this device set: its own record leads.
            guard records[index].setBy != nil else { continue }
            records[index].setBy = meal.by
            records[index].carbs = meal.carbs
            records[index].bolus = meal.bolus
            records[index].confirmedAt = confirmedAt
            if records[index].endedAt != nil {
                // Listed again after it was withdrawn: it shows again, with no alarm.
                records[index].endedAt = nil
                records[index].alarmOn = nil
            }
        }

        let listed = Set(shared.map(\.id))
        var withdrawn: [MealReminderRecord] = []
        for index in records.indices {
            let record = records[index]
            guard record.setBy != nil, record.endedAt == nil, !listed.contains(record.commandID),
                  let fireDate = record.fireDate, now < fireDate.addingTimeInterval(MealCountdown.eatNowFor)
            else { continue }
            if record.ringsHere, fireDate > now { withdrawn.append(record) }
            records[index].endedAt = now
        }
        return withdrawn
    }
}
