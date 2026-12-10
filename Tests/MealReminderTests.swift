// LoopFollow
// MealReminderTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct MealReminderTests {
    private let uuid = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func record(_ commandID: String, type: String = "meal", minutes: Int = 15, sentAgo: TimeInterval = 10,
                        confirmed: Bool = false, ended: Bool = false) -> MealReminderRecord
    {
        var record = MealReminderRecord(commandID: commandID, commandType: type, minutes: minutes,
                                        carbs: 45, bolus: 2.4, sentAt: now.addingTimeInterval(-sentAgo))
        if confirmed { record.confirmedAt = now.addingTimeInterval(-5) }
        if ended { record.endedAt = now.addingTimeInterval(-1) }
        return record
    }

    private func reply(_ status: String, type: String = "meal", commandID: String? = nil, body: String? = nil) -> MealReminderReplyInfo {
        var userInfo: [AnyHashable: Any] = ["command_status": status, "command_type": type]
        if let commandID { userInfo["command_id"] = commandID }
        if let body { userInfo["aps"] = ["alert": ["title": "Command Failed", "body": body]] }
        return MealReminderReplyInfo(userInfo: userInfo)!
    }

    // MARK: - Command id

    @Test("The command id carries the reminder minutes")
    func commandIDCarriesMinutes() {
        let id = MealReminder.commandID(reminderMinutes: 15, uuid: uuid)
        #expect(id == uuid.uuidString + ".mr15")
        #expect(MealReminder.minutes(inCommandID: id) == 15)
        #expect(MealReminder.alarmID(forCommandID: id) == uuid)
    }

    @Test("Without a reminder, or with one out of range, the command id is the plain UUID")
    func plainCommandID() {
        #expect(MealReminder.commandID(reminderMinutes: nil, uuid: uuid) == uuid.uuidString)
        #expect(MealReminder.commandID(reminderMinutes: 0, uuid: uuid) == uuid.uuidString)
        #expect(MealReminder.commandID(reminderMinutes: 61, uuid: uuid) == uuid.uuidString)
        #expect(MealReminder.minutes(inCommandID: uuid.uuidString) == nil)
    }

    @Test("Malformed minutes are not read")
    func malformedMinutes() {
        for id in ["X.mr", "X.mr0", "X.mr61", "X.mr123", "X.mr1x", "X.mr-5", "X.mr 5", "X.mw", "X.mw0", "X.mx15", "X.m15"] {
            #expect(MealReminder.minutes(inCommandID: id) == nil, "\(id)")
            #expect(MealReminder.ringsOnWatch(commandID: id) == false, "\(id)")
        }
        #expect(MealReminder.minutes(inCommandID: "X.mr60") == 60)
        #expect(MealReminder.minutes(inCommandID: "X.mr1") == 1)
    }

    @Test("A command the watch sends carries that the watch rings its reminder")
    func watchCommandID() {
        let id = MealReminder.commandID(reminderMinutes: 20, ringsOnWatch: true, uuid: uuid)
        #expect(id == uuid.uuidString + ".mw20")
        #expect(MealReminder.minutes(inCommandID: id) == 20)
        #expect(MealReminder.ringsOnWatch(commandID: id))
        #expect(MealReminder.alarmID(forCommandID: id) == uuid)
        #expect(MealReminder.ringsOnWatch(commandID: MealReminder.commandID(reminderMinutes: 20, uuid: uuid)) == false)
        #expect(MealReminder.commandID(reminderMinutes: nil, ringsOnWatch: true, uuid: uuid) == uuid.uuidString)
    }

    @Test("The watch alerts when the reminder is due and twice more, a minute apart")
    func watchAlerts() {
        #expect(MealReminder.watchAlertOffsets == [0, 60, 120])
        #expect(MealReminder.watchAlertIDs(forCommandID: "A.mw15") == [
            "mealReminder.A.mw15.1", "mealReminder.A.mw15.2", "mealReminder.A.mw15.3",
        ])
    }

    @Test("Presets keep at most three in-range minutes, ascending and without repeats")
    func sanitizedPresets() {
        #expect(MealReminder.sanitizedPresets([30, 15, 15, 0, 61, 45, 5]) == [5, 15, 30])
        #expect(MealReminder.sanitizedPresets([]) == [])
    }

    @Test("The summary leaves out a part that is zero")
    func summary() {
        #expect(MealReminder.summary(carbs: 45, bolus: 2.4) == "45 g · 2.40 U")
        #expect(MealReminder.summary(carbs: 0, bolus: 2.4) == "2.40 U")
        #expect(MealReminder.summary(carbs: 45, bolus: 0) == "45 g")
        #expect(MealReminder.summary(carbs: 0, bolus: 0) == "")
    }

    // MARK: - Replies

    @Test("Only replies to meal and bolus commands are read")
    func replyParsing() {
        #expect(MealReminderReplyInfo(userInfo: ["command_status": "success", "command_type": "temp_target"]) == nil)
        #expect(MealReminderReplyInfo(userInfo: ["command_type": "meal"]) == nil)
        let failure = reply("failed", type: "bolus", commandID: "", body: "Max IOB")
        #expect(failure.succeeded == false)
        #expect(failure.commandID == nil)
        #expect(failure.message == "Max IOB")
    }

    @Test("A success starts the waiting reminder from when it was received")
    func successArms() {
        let waiting = record("A.mr15")
        let action = MealReminderReply.action(for: reply("success", commandID: "A.mr15"), records: [waiting], receivedAt: now)
        guard case let .arm(armed) = action else {
            Issue.record("expected arm, got \(String(describing: action))")
            return
        }
        #expect(armed.confirmedAt == now)
        #expect(armed.fireDate == now.addingTimeInterval(15 * 60))
        #expect(armed.carbs == 45)
    }

    @Test("A bolus's second success changes nothing")
    func secondSuccessIgnored() {
        let counting = record("A.mr15", type: "bolus", confirmed: true)
        #expect(MealReminderReply.action(for: reply("success", type: "bolus", commandID: "A.mr15"), records: [counting], receivedAt: now) == nil)
    }

    @Test("A failure cancels the reminder, also after a success")
    func failureCancels() {
        let counting = record("A.mr15", type: "bolus", confirmed: true)
        let action = MealReminderReply.action(
            for: reply("failed", type: "bolus", commandID: "A.mr15", body: "Bolus failed"), records: [counting], receivedAt: now
        )
        #expect(action == .cancel(counting, reason: "Bolus failed"))
    }

    @Test("A reply for a command this phone has no record of starts the reminder its id carries")
    func watchCommandArms() {
        let action = MealReminderReply.action(for: reply("success", type: "bolus", commandID: "W.mr20"), records: [], receivedAt: now)
        guard case let .arm(armed) = action else {
            Issue.record("expected arm, got \(String(describing: action))")
            return
        }
        #expect(armed.minutes == 20)
        #expect(armed.commandType == "bolus")
        #expect(armed.confirmedAt == now)
    }

    @Test("A reply to a command the watch sent starts a reminder the watch rings")
    func watchReplyArms() {
        let action = MealReminderReply.action(for: reply("success", type: "bolus", commandID: "W.mw20"), records: [], receivedAt: now)
        guard case let .arm(armed) = action else {
            Issue.record("expected arm, got \(String(describing: action))")
            return
        }
        #expect(armed.ringsOnWatch)
        #expect(armed.minutes == 20)
        #expect(record("A.mr15").ringsOnWatch == false)
    }

    @Test("A reminder cancelled before its record arrived is kept ended, so Trio's reply does not start it")
    func cancelledBeforeRecord() {
        let cancelled = MealReminderRecord.cancelled(commandID: "W.mw20", at: now)
        #expect(cancelled.endedAt == now)
        #expect(cancelled.minutes == 20)
        #expect(MealReminderReply.action(for: reply("success", type: "bolus", commandID: "W.mw20"), records: [cancelled], receivedAt: now) == nil)
        #expect(MealReminderStore.pruned([cancelled], now: now).count == 1)
    }

    @Test("A reply for a command without a reminder does nothing")
    func noReminder() {
        #expect(MealReminderReply.action(for: reply("success", commandID: "P"), records: [record("A.mr15")], receivedAt: now) == nil)
    }

    @Test("A reply without a command id goes to the newest waiting reminder of its type")
    func replyWithoutID() {
        let older = record("A.mr15", sentAgo: 120)
        let newer = record("B.mr30", sentAgo: 20)
        let bolus = record("C.mr10", type: "bolus", sentAgo: 5)
        let stale = record("D.mr10", sentAgo: MealReminderStore.waitLimit + 60)
        let action = MealReminderReply.action(for: reply("success"), records: [older, newer, bolus, stale], receivedAt: now)
        guard case let .arm(armed) = action else {
            Issue.record("expected arm, got \(String(describing: action))")
            return
        }
        #expect(armed.commandID == "B.mr30")
        #expect(MealReminderReply.action(for: reply("success"), records: [stale], receivedAt: now) == nil)
    }

    @Test("An ended reminder is not started again by a reply read again")
    func endedIgnored() {
        let ended = record("A.mr15", confirmed: true, ended: true)
        #expect(MealReminderReply.action(for: reply("success", commandID: "A.mr15"), records: [ended], receivedAt: now) == nil)
        #expect(MealReminderReply.action(for: reply("failed", commandID: "A.mr15"), records: [ended], receivedAt: now) == nil)
    }

    // MARK: - Store

    @Test("Waiting reminders expire; ended and rung ones are kept a while")
    func pruning() {
        let waitingFresh = record("A", sentAgo: 60)
        let waitingStale = record("B", sentAgo: MealReminderStore.waitLimit + 1)
        let counting = record("C", confirmed: true)
        let endedRecently = record("D", ended: true)
        var endedLongAgo = record("E")
        endedLongAgo.endedAt = now.addingTimeInterval(-MealReminderStore.keepLimit - 1)
        let kept = MealReminderStore.pruned([waitingFresh, waitingStale, counting, endedRecently, endedLongAgo], now: now)
        #expect(kept.map(\.commandID) == ["A", "C", "D"])
    }
}
