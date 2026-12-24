// LoopFollow
// CGMCalibrationSharingTests.swift

// Fork-only.

import Foundation
@testable import LoopFollow
import Testing

struct CGMCalibrationSharingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func own(_ id: String, minutesAgo: Double, _ statuses: [CGMCalibrationStatus] = [.queued, .accepted]) -> CGMCalibrationRecord {
        let measured = now.addingTimeInterval(-minutesAgo * 60)
        var events = [CGMCalibrationEvent(status: .sent, at: measured.addingTimeInterval(30), reason: nil, local: true)]
        for (index, status) in statuses.enumerated() {
            events.append(CGMCalibrationEvent(status: status, at: measured.addingTimeInterval(60 + Double(index) * 200), reason: nil, local: false))
        }
        return CGMCalibrationRecord(commandID: id, glucose: 104, measuredAt: measured, sentAt: measured.addingTimeInterval(30),
                                    sentBy: "Dad", mmol: false, flags: [], events: events)
    }

    @Test("a device lists its calibrations of the last day with where each stands")
    func lists() {
        let listed = CGMCalibrationSharing.list(records: [own("old", minutesAgo: 25 * 60), own("a", minutesAgo: 50), own("b", minutesAgo: 10, [.queued])], now: now)
        #expect(listed.map { $0["id"] as? String } == ["a", "b"])
        #expect(listed[0]["status"] as? String == "accepted")
        #expect(listed[1]["status"] as? String == "queued")
        #expect(listed[0]["mgdl"] as? Int == 104)
        #expect(listed[0]["at"] as? Double == now.addingTimeInterval(-3000).timeIntervalSince1970)
        #expect(listed[0]["statusAt"] as? Double == now.addingTimeInterval(-3000 + 260).timeIntervalSince1970)
        let many = (0 ..< 20).map { own("m\($0)", minutesAgo: Double(100 - $0)) }
        #expect(CGMCalibrationSharing.list(records: many, now: now).count == CGMCalibrationSharing.maxListed)
        #expect(CGMCalibrationSharing.list(records: many, now: now).last?["id"] as? String == "m19")
    }

    @Test("the hub's list becomes records that stand where the sender's do")
    func recordsFromTheHub() throws {
        let at = now.addingTimeInterval(-600).timeIntervalSince1970
        let json: [String: Any] = ["calibrations": [
            ["id": "x", "at": at, "mgdl": 98, "status": "accepted", "statusAt": at + 240, "sentAt": at + 30, "by": "Mom"],
            ["id": "y", "at": at + 60, "mgdl": 101, "status": "queued", "statusAt": at + 100, "sentAt": at + 90, "by": ""],
            ["id": "z", "at": at + 120, "mgdl": 110, "status": "sent", "sentAt": at + 130, "by": "Mom"],
            ["id": "bad", "at": at, "mgdl": 98, "status": "applied", "by": "Mom"],
            ["id": "", "at": at, "mgdl": 98, "status": "accepted", "by": "Mom"],
        ]]
        let data = try JSONSerialization.data(withJSONObject: json)
        let records = try #require(CGMCalibrationSharing.records(from: data, mmol: false))
        #expect(records.map(\.commandID) == ["x", "y", "z"])
        #expect(records[0].status == .accepted)
        #expect(records[0].sentBy == "Mom")
        #expect(records[0].glucose == 98)
        #expect(records[0].measuredAt == Date(timeIntervalSince1970: at))
        #expect(records[0].current?.at == Date(timeIntervalSince1970: at + 240))
        #expect(records[0].answerDue == nil)
        #expect(records[1].status == .queued)
        #expect(records[1].sentBy == "Another device")
        #expect(records[2].status == .sent)
        #expect(CGMCalibrationSharing.records(from: Data("[]".utf8), mmol: false) == nil)
        #expect(CGMCalibrationSharing.records(from: Data("{\"calibrations\":[]}".utf8), mmol: false) == [])
    }

    @Test("status changes and the sender's warnings travel with a calibration")
    func historyAndWarnings() throws {
        var mine = own("a", minutesAgo: 50)
        mine.flags = [CGMCalibrationFlag(id: "changing", title: "BG is changing", detail: "It moved 12 in 15 min.", blocks: false)]
        mine.events[2] = CGMCalibrationEvent(status: .accepted, at: mine.events[2].at, reason: "taken", local: false)
        var listed = CGMCalibrationSharing.list(records: [mine], now: now)
        #expect((listed[0]["events"] as? [[String: Any]])?.count == 3)
        #expect((listed[0]["flags"] as? [[String: Any]])?.first?["title"] as? String == "BG is changing")
        listed[0]["by"] = "Mom"
        let data = try JSONSerialization.data(withJSONObject: ["calibrations": listed])
        let back = try #require(CGMCalibrationSharing.records(from: data, mmol: false)?.first)
        #expect(back.events == mine.events)
        #expect(back.flags == mine.flags)
        #expect(back.status == .accepted)
        #expect(back.reason == "taken")
        #expect(back.queuedAt == mine.queuedAt)
        #expect(back.sentBy == "Mom")
    }

    @Test("a device's own record leads; the others' join it in order of time")
    func joined() throws {
        let mine = own("a", minutesAgo: 50)
        let at = now.addingTimeInterval(-600).timeIntervalSince1970
        let json: [String: Any] = ["calibrations": [
            ["id": "a", "at": at - 2400, "mgdl": 104, "status": "queued", "statusAt": at, "sentAt": at, "by": "Dad"],
            ["id": "x", "at": at, "mgdl": 98, "status": "accepted", "statusAt": at + 240, "sentAt": at + 30, "by": "Mom"],
        ]]
        let others = try #require(CGMCalibrationSharing.records(from: try JSONSerialization.data(withJSONObject: json), mmol: false))
        let all = CGMCalibrationSharing.joined(own: [mine], others: others)
        #expect(all.map(\.commandID) == ["a", "x"])
        #expect(all[0] == mine)
        #expect(all[1].sentBy == "Mom")
        // The other device's finger stick is no plain finger stick on the graph any more.
        let entry = ManualGlucoseEntries.Entry(date: Date(timeIntervalSince1970: at + 5), mgdl: 98)
        #expect(ManualGlucoseEntries.matches(entry, all[1]))
    }
}
