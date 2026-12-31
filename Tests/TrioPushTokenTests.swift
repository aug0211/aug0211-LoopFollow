// LoopFollow
// TrioPushTokenTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct TrioPushTokenTests {
    private static let checked = Date(timeIntervalSince1970: 1_800_000_000)
    private static let fallback = PushNotificationManager.staleTokenMessage

    private func profile(_ extra: String) throws -> NSProfile {
        let json = """
        {"defaultProfile": "Default", "units": "mg/dL", "store": {}, "deviceToken": "abc"\(extra)}
        """
        return try JSONDecoder().decode(NSProfile.self, from: Data(json.utf8))
    }

    @Test("both fields are read when Trio reports them")
    func decodesPresent() throws {
        let profile = try profile(#", "pushTokenStatus": "rejected", "pushTokenCheckedAt": "2027-01-15T08:00:00.000Z""#)
        #expect(profile.pushTokenStatus == "rejected")
        #expect(profile.pushTokenCheckedAt == "2027-01-15T08:00:00.000Z")
        #expect(TrioPushToken.Status(profile.pushTokenStatus) == .rejected)
        #expect(try TrioPushToken.Status(self.profile(#", "pushTokenStatus": "ok""#).pushTokenStatus) == .ok)
    }

    @Test("an older Trio that reports nothing is unknown, never rejected")
    func decodesAbsent() throws {
        let profile = try profile("")
        #expect(profile.pushTokenStatus == nil)
        #expect(profile.pushTokenCheckedAt == nil)
        #expect(TrioPushToken.Status(profile.pushTokenStatus) == .unknown)
        #expect(profile.deviceToken == "abc")
    }

    @Test("a value this build does not know, or one of the wrong type, is unknown and does not fail the profile")
    func decodesUnknown() throws {
        #expect(try TrioPushToken.Status(profile(#", "pushTokenStatus": "pending""#).pushTokenStatus) == .unknown)
        let wrongType = try profile(#", "pushTokenStatus": 3, "pushTokenCheckedAt": false"#)
        #expect(wrongType.pushTokenStatus == nil)
        #expect(wrongType.pushTokenCheckedAt == nil)
        #expect(wrongType.deviceToken == "abc")
        #expect(TrioPushToken.Status("") == .unknown)
        #expect(TrioPushToken.Status(" Rejected ") == .rejected)
    }

    @Test("only a rejected token warns")
    func warnsOnlyWhenRejected() {
        #expect(TrioPushToken.warns(status: .rejected, checkedAt: Self.checked, acceptedAt: nil))
        #expect(TrioPushToken.warns(status: .rejected, checkedAt: nil, acceptedAt: nil))
        #expect(!TrioPushToken.warns(status: .ok, checkedAt: Self.checked, acceptedAt: nil))
        #expect(!TrioPushToken.warns(status: .unknown, checkedAt: nil, acceptedAt: nil))
    }

    @Test("a command Apple accepted after Trio's check ends the warning; one before it does not")
    func acceptedSendEndsWarning() {
        #expect(!TrioPushToken.warns(status: .rejected, checkedAt: Self.checked, acceptedAt: Self.checked.addingTimeInterval(60)))
        #expect(TrioPushToken.warns(status: .rejected, checkedAt: Self.checked, acceptedAt: Self.checked.addingTimeInterval(-60)))
        #expect(!TrioPushToken.warns(status: .rejected, checkedAt: nil, acceptedAt: Self.checked))
    }

    @Test("a failed send says Trio is recovering only when Trio reported the rejection")
    func failedSendMessageChoice() {
        let recovering = TrioPushToken.failedSendMessage(status: .rejected, checkedAt: Self.checked, fallback: Self.fallback)
        #expect(recovering != Self.fallback)
        #expect(recovering.contains("Trio already knows"))
        #expect(!recovering.contains("Open Trio"))
        #expect(TrioPushToken.failedSendMessage(status: .rejected, checkedAt: nil, fallback: Self.fallback).contains("Trio already knows and"))
        #expect(TrioPushToken.failedSendMessage(status: .ok, checkedAt: nil, fallback: Self.fallback) == Self.fallback)
        #expect(TrioPushToken.failedSendMessage(status: .unknown, checkedAt: nil, fallback: Self.fallback) == Self.fallback)
    }

    @Test("when Trio lately found its token working, a failed send blames Apple's service and does not ask for Trio to be opened")
    func failedSendWithWorkingToken() {
        let soon = Self.checked.addingTimeInterval(20 * 60)
        let working = TrioPushToken.failedSendMessage(status: .ok, checkedAt: Self.checked, fallback: Self.fallback, now: soon)
        #expect(working != Self.fallback)
        #expect(working.contains("Trio reports the token as working"))
        #expect(working.contains("another device"))
        #expect(!working.contains("Open Trio"))
        // An old check is no news about the token now.
        let later = Self.checked.addingTimeInterval(TrioPushToken.recentCheck + 60)
        #expect(TrioPushToken.failedSendMessage(status: .ok, checkedAt: Self.checked, fallback: Self.fallback, now: later) == Self.fallback)
        // Nor is one from the future, beyond a few minutes of clock difference.
        let before = Self.checked.addingTimeInterval(-3600)
        #expect(TrioPushToken.failedSendMessage(status: .ok, checkedAt: Self.checked, fallback: Self.fallback, now: before) == Self.fallback)
    }

    @Test("the warning and the settings line carry the time of Trio's check")
    func textsCarryTheCheckTime() {
        let now = Self.checked.addingTimeInterval(300)
        #expect(TrioPushToken.warning(checkedAt: Self.checked, now: now).contains("(checked "))
        #expect(!TrioPushToken.warning(checkedAt: nil, now: now).contains("checked"))
        #expect(TrioPushToken.watchWarning(checkedAt: Self.checked, now: now).contains("(checked "))
        #expect(TrioPushToken.settingsLine(status: .rejected, checkedAt: Self.checked, now: now).hasPrefix("Trio Push Token: Rejected by Apple (checked "))
        #expect(TrioPushToken.settingsLine(status: .ok, checkedAt: nil, now: now) == "Trio Push Token: Accepted by Apple")
        #expect(TrioPushToken.settingsLine(status: .unknown, checkedAt: Self.checked, now: now) == "Trio Push Token: Not reported by Trio")
    }
}
