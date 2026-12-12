// LoopFollow
// RecentTreatmentsTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct RecentTreatmentsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let site = MainViewController.TreatmentsSite(url: "https://a.example", token: "token-a", hubURL: "")

    /// A Nightscout `_id` inserted `minutes` from now.
    private func id(_ minutes: Double) -> String {
        String(format: "%08x", UInt32(now.timeIntervalSince1970 + minutes * 60)) + "0000000000000000"
    }

    private func entry(_ minutes: Double, _ fields: [String: Any]) -> [String: AnyObject] {
        var entry: [String: Any] = [
            "_id": id(minutes),
            "created_at": ISO8601DateFormatter().string(from: now.addingTimeInterval(minutes * 60)),
        ]
        entry.merge(fields) { $1 }
        return entry.mapValues { $0 as AnyObject }
    }

    @Test("Boluses, SMBs and carbs are kept with their ids; a meal bolus gives both, old entries are dropped")
    func parse() {
        let list = RecentTreatments.parse([
            entry(-12, ["eventType": "SMB", "insulin": 1.0]),
            entry(-2, ["eventType": "Correction Bolus", "insulin": 0.5, "automatic": true]),
            entry(-15, ["eventType": "Meal Bolus", "insulin": 2.0, "carbs": 30]),
            entry(-30, ["eventType": "Temp Basal", "rate": 0]),
            entry(-7 * 60, ["eventType": "Correction Bolus", "insulin": 3.0]),
        ], now: now)
        #expect(list.map(\.kind) == [.bolus, .carbs, .automaticBolus, .automaticBolus])
        #expect(list.map(\.amount) == [2, 30, 1, 0.5])
    }

    @Test("Only treatments after the screen's marker, up to the newest loaded, are new")
    func newSinceScreenOpened() {
        let list = RecentTreatments.parse([
            entry(-20, ["eventType": "Correction Bolus", "insulin": 2.0]),
            entry(-12, ["eventType": "SMB", "insulin": 1.0]),
            entry(-2, ["eventType": "SMB", "insulin": 0.5]),
        ], now: now)
        let origin = RemoteCommandOrigin.phone(screenOpenedWith: id(-20), site: site)
        #expect(origin.newTreatments(current: id(-2), currentSite: site, list: list).map(\.amount) == [1, 0.5])
        #expect(origin.newTreatments(current: id(-12), currentSite: site, list: list).map(\.amount) == [1])
        #expect(RemoteCommandOrigin.watch.newTreatments(current: id(-2), currentSite: site, list: list).isEmpty)

        let other = MainViewController.TreatmentsSite(url: "https://b.example", token: "token-a", hubURL: "")
        #expect(origin.newTreatments(current: id(-2), currentSite: other, list: list).isEmpty)
    }

    @Test("After the confirmation listed them, the command counts them as seen")
    func caughtUp() {
        let origin = RemoteCommandOrigin.phone(screenOpenedWith: id(-20), site: site)
        let caught = origin.caughtUp(to: id(-2), site: site)
        #expect(caught == .phone(screenOpenedWith: id(-2), site: site))
        #expect(caught.knownThroughID(current: id(-2), currentSite: site) == id(-2))
        #expect(RemoteCommandOrigin.watch.caughtUp(to: id(-2), site: site) == .watch)
    }

    @Test("The note lists each new treatment and the IOB")
    func note() {
        let time: (Date) -> String = { _ in "9:34 PM" }
        let smb = RecentTreatment(id: id(-12), date: now, kind: .automaticBolus, amount: 1)
        #expect(RecentTreatments.describe(smb, time: time) == "Automatic \(InsulinFormatter.shared.string(1.0)) U at 9:34 PM")
        let note = RecentTreatments.note([smb], iob: "5.9")
        #expect(note?.hasPrefix("New since you opened this screen:\n• Automatic 1 U at ") == true)
        #expect(note?.contains("IOB is now 5.9 U.") == true)
        #expect(RecentTreatments.note([], iob: "5.9") == nil)
    }
}
