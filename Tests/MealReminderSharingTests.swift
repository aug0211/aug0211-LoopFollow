// LoopFollow
// MealReminderSharingTests.swift

import Foundation
@testable import LoopFollow
import Testing

/// A meal reminder set on one device shows on all of the patient's devices through LF Hub, and
/// each device controls only itself (`MealReminderSharing`).
struct MealReminderSharingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let ownID = "6F9619FF-8B86-D011-B42D-00C04FC964FF.mr15"
    private let otherID = "0A1B2C3D-0000-4000-8000-000000000000.mr30"

    /// A reminder this device set, confirmed `ago` seconds ago.
    private func own(_ commandID: String, confirmedAgo ago: TimeInterval = 60) -> MealReminderRecord {
        var record = MealReminderRecord(commandID: commandID, commandType: "meal",
                                        minutes: MealReminder.minutes(inCommandID: commandID) ?? 15,
                                        carbs: 45, bolus: 2.4, sentAt: now.addingTimeInterval(-ago - 5))
        record.confirmedAt = now.addingTimeInterval(-ago)
        return record
    }

    /// A reminder another device set, due in `minutes`, as the hub lists it.
    private func shared(_ id: String, dueIn minutes: Double = 20, by: String = "Dad") -> SharedMeal {
        SharedMeal(id: id, dueAt: now.addingTimeInterval(minutes * 60), carbs: 30, bolus: 1.5, by: by)
    }

    private func merged(_ meals: [SharedMeal], into records: [MealReminderRecord] = []) -> (records: [MealReminderRecord], withdrawn: [MealReminderRecord]) {
        var records = records
        let withdrawn = MealReminderSharing.merge(meals, into: &records, now: now)
        return (records, withdrawn)
    }

    // MARK: - The hub's list

    @Test("The hub's list is read with who set each reminder")
    func readsTheHubsList() {
        let json = #"{"meals":[{"id":"A.mr15","dueAt":1800000900,"carbs":30,"bolus":2.5,"by":"Dad"},{"dueAt":1800000900},{"id":"B.mr30","dueAt":1800001800}]}"#
        let meals = SharedMeal.list(from: Data(json.utf8))
        #expect(meals?.count == 2)
        #expect(meals?.first == SharedMeal(id: "A.mr15", dueAt: Date(timeIntervalSince1970: 1_800_000_900), carbs: 30, bolus: 2.5, by: "Dad"))
        #expect(meals?.last?.by == "")
        #expect(meals?.last?.carbs == 0)
    }

    @Test("Data that is no list is not read as an empty one, so nothing is withdrawn for it")
    func otherDataIsNoList() {
        #expect(SharedMeal.list(from: Data(#"{"change":3}"#.utf8)) == nil)
        #expect(SharedMeal.list(from: Data("[]".utf8)) == nil)
        #expect(SharedMeal.list(from: Data(#"{"meals":[]}"#.utf8)) == [])
    }

    // MARK: - Taking the hub's list

    @Test("A reminder another device set shows here, due when the hub says, with no alarm")
    func othersReminderShows() {
        let meal = shared(otherID)
        let (records, withdrawn) = merged([meal])
        #expect(withdrawn.isEmpty)
        #expect(records.count == 1)
        #expect(records[0].setBy == "Dad")
        #expect(records[0].isShared)
        #expect(records[0].fireDate == meal.dueAt)
        #expect(records[0].minutes == 30)
        #expect(!records[0].ringsHere)
        #expect(MealCountdown.current(records: records, now: now) == meal.countdown)
    }

    @Test("A reminder this device set is left as it is when the hub lists it")
    func ownReminderIsLeftAlone() {
        let mine = own(ownID)
        let listed = SharedMeal(id: ownID, dueAt: now.addingTimeInterval(999), carbs: 1, bolus: 1, by: "Me")
        let (records, withdrawn) = merged([listed], into: [mine])
        #expect(records == [mine])
        #expect(withdrawn.isEmpty)
    }

    @Test("Listed again, a reminder keeps what this device did with it")
    func relistingKeepsThisDevicesChoices() {
        var (records, _) = merged([shared(otherID)])
        records[0].hiddenAt = now
        records[0].alarmOn = false
        let (again, withdrawn) = merged([SharedMeal(id: otherID, dueAt: now.addingTimeInterval(1200), carbs: 60, bolus: 3, by: "Dad")], into: records)
        #expect(withdrawn.isEmpty)
        #expect(again.count == 1)
        #expect(again[0].hiddenAt == now)
        #expect(again[0].alarmOn == false)
        #expect(again[0].carbs == 60)
        #expect(MealCountdown.current(records: again, now: now) == nil)
    }

    @Test("A reminder withdrawn before it is due ends here, and its alarm is handed back to stop")
    func withdrawnReminderEnds() {
        var (records, _) = merged([shared(otherID), shared("C.mr15", dueIn: 10)])
        let ringing = records.firstIndex { $0.commandID == otherID }!
        records[ringing].alarmOn = true
        let (after, withdrawn) = merged([], into: records)
        #expect(withdrawn.map(\.commandID) == [otherID])
        #expect(after.allSatisfy { $0.endedAt == now })
        #expect(MealCountdown.current(records: after, now: now) == nil)
    }

    @Test("A reminder that rang out is not counted as withdrawn when the hub drops it")
    func rungOutReminderIsNotWithdrawn() {
        var (records, _) = merged([shared(otherID, dueIn: 1)])
        records[0].alarmOn = true
        var later = records
        let afterItsTime = now.addingTimeInterval(60 + MealCountdown.eatNowFor + 1)
        let withdrawn = MealReminderSharing.merge([], into: &later, now: afterItsTime)
        #expect(withdrawn.isEmpty)
        #expect(later[0].endedAt == nil)
    }

    @Test("A reminder due already that the hub drops ends here without an alarm to stop")
    func dueReminderDroppedEndsQuietly() {
        var (records, _) = merged([shared(otherID, dueIn: 1)])
        records[0].alarmOn = true
        var later = records
        let whileDue = now.addingTimeInterval(120)
        let withdrawn = MealReminderSharing.merge([], into: &later, now: whileDue)
        #expect(withdrawn.isEmpty)
        #expect(later[0].endedAt == whileDue)
    }

    @Test("A withdrawn reminder the hub lists again shows again, with no alarm")
    func relistedAfterWithdrawalShowsAgain() {
        var (records, _) = merged([shared(otherID)])
        records[0].alarmOn = true
        let (ended, _) = merged([], into: records)
        let (again, _) = merged([shared(otherID)], into: ended)
        #expect(again[0].endedAt == nil)
        #expect(!again[0].ringsHere)
        #expect(MealCountdown.current(records: again, now: now)?.id == otherID)
    }

    @Test("Taking the hub's list never ends a reminder this device set")
    func ownReminderIsNeverWithdrawn() {
        let mine = own(ownID)
        let (records, withdrawn) = merged([], into: [mine])
        #expect(records == [mine])
        #expect(withdrawn.isEmpty)
    }

    // MARK: - What this device tells the hub

    private func ids(_ lists: [String: Any], _ key: String) -> [String] {
        if key == MealReminderSharing.setKey {
            return (lists[key] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
        return lists[key] as? [String] ?? []
    }

    @Test("A device lists the reminders it set, not those it only shows")
    func listsWhatItSet() {
        let mine = own(ownID)
        let (records, _) = merged([shared(otherID)], into: [mine])
        let lists = MealReminderSharing.lists(records: records, now: now)
        #expect(ids(lists, MealReminderSharing.setKey) == [ownID])
        #expect(ids(lists, MealReminderSharing.hiddenKey).isEmpty)
        #expect(ids(lists, MealReminderSharing.alarmsKey).isEmpty)
        let entry = (lists[MealReminderSharing.setKey] as? [[String: Any]])?.first
        #expect(entry?["dueAt"] as? Double == mine.fireDate?.timeIntervalSince1970)
        #expect(entry?["carbs"] as? Double == 45)
        #expect(entry?["bolus"] as? Double == 2.4)
    }

    @Test("A device always lists all three, also when it has none: that is how the hub knows it shares")
    func listsAreAlwaysAllThree() {
        let lists = MealReminderSharing.lists(records: [], now: now)
        #expect(Set(lists.keys) == [MealReminderSharing.setKey, MealReminderSharing.hiddenKey, MealReminderSharing.alarmsKey])
        #expect((lists[MealReminderSharing.setKey] as? [[String: Any]])?.isEmpty == true)
        #expect((lists[MealReminderSharing.hiddenKey] as? [String])?.isEmpty == true)
        #expect((lists[MealReminderSharing.alarmsKey] as? [String])?.isEmpty == true)
        #expect(JSONSerialization.isValidJSONObject(lists))
        // And with the client settings the app uploads.
        let settings = HubClient.currentClientSettings()
        #expect(settings[MealReminderSharing.setKey] is [[String: Any]])
        #expect(settings[MealReminderSharing.hiddenKey] is [String])
        #expect(settings[MealReminderSharing.alarmsKey] is [String])
    }

    @Test("An iPhone lists the reminder its own watch sent: the hub takes no list from a watch")
    func listsWhatItsWatchSent() {
        let watchSent = own("6F9619FF-8B86-D011-B42D-00C04FC964FF.mw15")
        #expect(watchSent.ringsOnWatch)
        let lists = MealReminderSharing.lists(records: [watchSent], now: now)
        #expect(ids(lists, MealReminderSharing.setKey) == [watchSent.commandID])
    }

    @Test("A reminder that is due stays listed for its ten minutes, and no alarm is listed for one that rang")
    func dueRemindersStayListed() {
        // Confirmed 16 minutes ago with 15 minutes to run: due a minute ago.
        let mine = own(ownID, confirmedAgo: 16 * 60)
        var (records, _) = merged([shared(otherID, dueIn: -1)], into: [mine])
        let theirs = records.firstIndex { $0.commandID == otherID }!
        records[theirs].alarmOn = true
        let lists = MealReminderSharing.lists(records: records, now: now)
        #expect(ids(lists, MealReminderSharing.setKey) == [ownID])
        #expect(ids(lists, MealReminderSharing.alarmsKey).isEmpty)
    }

    @Test("A device never lists an alarm for a reminder it set itself")
    func ownAlarmIsNotListed() {
        var mine = own(ownID)
        mine.alarmOn = true
        let lists = MealReminderSharing.lists(records: [mine], now: now)
        #expect(ids(lists, MealReminderSharing.alarmsKey).isEmpty)
        #expect(ids(lists, MealReminderSharing.setKey) == [ownID])
    }

    @Test("Hidden or answered here, a reminder this device set stays listed for the others")
    func hidingEndsItForNoOneElse() {
        var hidden = own(ownID)
        hidden.hiddenAt = now
        var answered = own("B.mr15")
        answered.answeredAt = now
        let lists = MealReminderSharing.lists(records: [hidden, answered], now: now)
        #expect(Set(ids(lists, MealReminderSharing.setKey)) == [ownID, "B.mr15"])
        #expect(Set(ids(lists, MealReminderSharing.hiddenKey)) == [ownID, "B.mr15"])
    }

    @Test("A reminder that ended, was never confirmed, or is over is not listed")
    func endedRemindersAreNotListed() {
        var failed = own(ownID)
        failed.endedAt = now
        let waiting = MealReminderRecord(commandID: "W.mr15", commandType: "meal", minutes: 15, carbs: 1, bolus: 0, sentAt: now)
        let over = own("O.mr15", confirmedAgo: 15 * 60 + MealCountdown.eatNowFor + 1)
        let lists = MealReminderSharing.lists(records: [failed, waiting, over], now: now)
        #expect(ids(lists, MealReminderSharing.setKey).isEmpty)
    }

    @Test("A device lists the others' reminders it rings for, until it hides them")
    func listsTheAlarmsItTurnedOn() {
        var (records, _) = merged([shared(otherID), shared("C.mr15", dueIn: 10)])
        let ringing = records.firstIndex { $0.commandID == otherID }!
        records[ringing].alarmOn = true
        var lists = MealReminderSharing.lists(records: records, now: now)
        #expect(ids(lists, MealReminderSharing.alarmsKey) == [otherID])
        #expect(ids(lists, MealReminderSharing.setKey).isEmpty)

        records[ringing].hiddenAt = now
        lists = MealReminderSharing.lists(records: records, now: now)
        #expect(ids(lists, MealReminderSharing.alarmsKey).isEmpty)
        #expect(ids(lists, MealReminderSharing.hiddenKey) == [otherID])
    }

    // MARK: - This device's own choices

    @Test("Until chosen, a device rings for what it set unless the watch does, and never for another's")
    func ringsHereByDefault() {
        #expect(own(ownID).ringsHere)
        #expect(!own("6F9619FF-8B86-D011-B42D-00C04FC964FF.mw15").ringsHere)
        var mine = own(ownID)
        mine.alarmOn = false
        #expect(!mine.ringsHere)
        var theirs = merged([shared(otherID)]).records[0]
        #expect(!theirs.ringsHere)
        theirs.alarmOn = true
        #expect(theirs.ringsHere)
    }

    @Test("A reminder hidden here does not show here")
    func hiddenReminderDoesNotShow() {
        var mine = own(ownID)
        #expect(MealCountdown(record: mine) != nil)
        mine.hiddenAt = now
        #expect(MealCountdown(record: mine) == nil)
    }

    @Test("A reminder saved by an earlier version reads as this device's own, with nothing chosen")
    func earlierRecordsStillRead() throws {
        let json = #"{"commandID":"X.mr15","commandType":"meal","minutes":15,"carbs":45,"bolus":2.4,"sentAt":700000000,"confirmedAt":700000010}"#
        let record = try JSONDecoder().decode(MealReminderRecord.self, from: Data(json.utf8))
        #expect(record.setBy == nil)
        #expect(record.hiddenAt == nil)
        #expect(record.alarmOn == nil)
        #expect(record.ringsHere)
    }

    // MARK: - Which reminder shows

    @Test("A countdown shows before a Time to eat, the newest of several that are due, and none once over")
    func whichShowsOnceOneIsDue() {
        let counting = shared("A.mr15", dueIn: 5).countdown
        let dueNow = shared("B.mr15", dueIn: -1).countdown
        let dueLonger = shared("C.mr15", dueIn: -6).countdown
        let over = MealCountdown(id: "D.mr15", dueAt: now.addingTimeInterval(-MealCountdown.eatNowFor - 1), carbs: 1, bolus: 0)
        #expect(MealCountdown.current(of: [dueNow, counting, dueLonger], now: now) == counting)
        #expect(MealCountdown.current(of: [dueLonger, dueNow], now: now) == dueNow)
        #expect(MealCountdown.current(of: [over], now: now) == nil)
        #expect(MealCountdown.current(of: [over, dueLonger], now: now) == dueLonger)
        #expect(MealCountdown.current(of: [], now: now) == nil)
        #expect(over.phase(at: now) == nil)
        #expect(dueNow.phase(at: now) == .due)
        #expect(counting.phase(at: now) == .counting)
    }

    // MARK: - The hub's bundle

    @Test("The bundle's part named meals is taken, and reads back as the hub's list")
    func bundlePartIsTaken() throws {
        let part: [String: Any] = ["meals": [["id": "A.mr15", "dueAt": 1_800_000_900, "carbs": 30, "bolus": 2.5, "by": "Dad"]]]
        let bundle: [String: Any] = ["version": 1, "epoch": "e", "parts": ["meals": ["fetchedAt": "2026-12-22T12:00:00Z", "data": part]]]
        let data = try JSONSerialization.data(withJSONObject: bundle)
        let hub = HubBundle(isActive: { true })
        let changed = hub.apply(data)
        #expect(changed == [.meals])
        #expect(HubBundle.Part.meals.task == nil)
        let stored = try #require(hub.stored(.meals))
        let meals = try #require(SharedMeal.list(from: stored))
        #expect(meals.count == 1)
        #expect(meals.first?.by == "Dad")
        #expect(meals.first?.dueAt == Date(timeIntervalSince1970: 1_800_000_900))
        // The same part again is no change, so nothing is taken twice.
        #expect(hub.apply(data).isEmpty)
    }

    // MARK: - A device that reads the hub's list beside its own reminders (the watch)

    @Test("The watch shows the hub's reminders beside its own, and its own as it has them")
    func watchShowsTheHubsListBesideItsOwn() {
        let fromHub = shared(otherID, dueIn: 5)
        #expect(MealCountdown.current(records: [], hubMeals: [fromHub], now: now) == fromHub.countdown)
        #expect(MealCountdown.current(records: [], hubMeals: [], now: now) == nil)
        // One it rings itself leads, also when the hub lists it with another time.
        let mine = own(ownID)
        let listedToo = SharedMeal(id: ownID, dueAt: now.addingTimeInterval(60), carbs: 1, bolus: 0, by: "Me")
        #expect(MealCountdown.current(records: [mine], hubMeals: [listedToo], now: now) == MealCountdown(record: mine))
        // One it cancelled itself stays off, whatever the hub lists.
        var cancelled = own(ownID)
        cancelled.endedAt = now
        #expect(MealCountdown.current(records: [cancelled], hubMeals: [listedToo], now: now) == nil)
    }

    @Test("A reminder the watch still waits on shows as the hub lists it: its iPhone heard Trio's reply")
    func watchShowsWhatItStillWaitsOn() {
        let waiting = MealReminderRecord(commandID: ownID, commandType: "bolus", minutes: 15, carbs: 0, bolus: 1, sentAt: now.addingTimeInterval(-30))
        #expect(waiting.isWaiting)
        let listed = SharedMeal(id: ownID, dueAt: now.addingTimeInterval(14 * 60), carbs: 0, bolus: 1, by: "Me")
        #expect(MealCountdown.current(records: [waiting], hubMeals: [listed], now: now) == listed.countdown)
        #expect(MealCountdown.current(records: [waiting], hubMeals: [], now: now) == nil)
    }

    // MARK: - Amounts another device lists

    @Test("Amounts no meal has are drawn as ones that can be drawn")
    func amountsStayDrawable() {
        #expect(MealReminder.shownCarbs(45.4) == 45)
        #expect(MealReminder.shownCarbs(0) == 0)
        #expect(MealReminder.shownCarbs(-3) == 0)
        #expect(MealReminder.shownCarbs(1e19) == 9999)
        #expect(MealReminder.shownCarbs(.infinity) == 0)
        #expect(MealReminder.shownCarbs(.nan) == 0)
        #expect(MealReminder.summary(carbs: 1e19, bolus: 1e19) == "9999 g · 999.00 U")
        #expect(MealReminder.summary(carbs: 0.2, bolus: 0) == "")
        let json = #"{"meals":[{"id":"A.mr15","dueAt":1800000900,"carbs":1e19,"bolus":-4,"by":"Dad"}]}"#
        let meal = SharedMeal.list(from: Data(json.utf8))?.first
        #expect(meal?.carbs == 9999)
        #expect(meal?.bolus == 0)
    }

    // MARK: - The Live Activity

    @Test("A Live Activity shows the soonest of this device's reminders and the one its update carries")
    func liveActivityShowsTheSoonest() {
        let mine = own(ownID) // due in 14 minutes
        let sooner = shared(otherID, dueIn: 5).countdown
        let later = shared(otherID, dueIn: 25).countdown
        #expect(MealCountdown.shown(sooner, records: [mine], now: now) == sooner)
        #expect(MealCountdown.shown(later, records: [mine], now: now)?.id == ownID)
        #expect(MealCountdown.shown(sooner, records: [], now: now) == sooner)
        #expect(MealCountdown.shown(nil, records: [mine], now: now)?.id == ownID)
    }

    @Test("A Live Activity shows what another device set only as its update carries it")
    func liveActivityTakesTheHubsWordForOthersReminders() {
        // Taken while LoopFollow was open, then withdrawn while it was closed: the update no longer carries it.
        let (records, _) = merged([shared(otherID, dueIn: 5)])
        #expect(MealCountdown.shown(nil, records: records, now: now) == nil)
        // This device's own still shows from the App Group, and the update's own choice with it.
        #expect(MealCountdown.shown(nil, records: records + [own(ownID)], now: now)?.id == ownID)
        let another = shared("C.mr15", dueIn: 8).countdown
        #expect(MealCountdown.shown(another, records: records, now: now) == another)
        #expect(MealCountdown.shown(another, records: records + [own(ownID)], now: now) == another)
    }

    @Test("A Live Activity leaves out a carried reminder this device set and hid, or saw end")
    func liveActivityLeavesOutOwnRemindersDismissedHere() {
        var mine = own(ownID)
        let carried = MealCountdown(record: mine)!
        #expect(MealCountdown.shown(carried, records: [mine], now: now) == carried)
        mine.hiddenAt = now
        #expect(MealCountdown.shown(carried, records: [mine], now: now) == nil)
        mine.hiddenAt = nil
        mine.endedAt = now
        #expect(MealCountdown.shown(carried, records: [mine], now: now) == nil)
    }

    @Test("A Live Activity leaves out a carried reminder this device hid, answered or saw end")
    func liveActivityLeavesOutWhatWasHiddenHere() {
        let carried = shared(otherID, dueIn: 5)
        var (records, _) = merged([carried])
        #expect(MealCountdown.shown(carried.countdown, records: records, now: now) == carried.countdown)
        records[0].hiddenAt = now
        #expect(MealCountdown.shown(carried.countdown, records: records, now: now) == nil)
        records[0].hiddenAt = nil
        records[0].answeredAt = now
        #expect(MealCountdown.shown(carried.countdown, records: records, now: now) == nil)
        records[0].answeredAt = nil
        records[0].endedAt = now
        #expect(MealCountdown.shown(carried.countdown, records: records, now: now) == nil)
    }

    @Test("A Live Activity whose last update is old shows no reminder that is over, and counts on before a Time to eat")
    func liveActivityFollowsTheClock() {
        let overCarried = MealCountdown(id: otherID, dueAt: now.addingTimeInterval(-MealCountdown.eatNowFor - 1), carbs: 1, bolus: 0)
        #expect(MealCountdown.shown(overCarried, records: [], now: now) == nil)
        // This device's own is due; the update carries another device's that still counts down.
        let mineDue = own(ownID, confirmedAgo: 16 * 60)
        let carried = shared(otherID, dueIn: 5).countdown
        #expect(MealCountdown.shown(carried, records: [mineDue], now: now) == carried)
        #expect(MealCountdown.shown(nil, records: [mineDue], now: now)?.id == ownID)
    }
}
