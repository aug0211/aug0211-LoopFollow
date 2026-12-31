// LoopFollow
// APNSFreshConnectionRetryTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct APNSFreshConnectionRetryTests {
    /// As `APNSDelivery.send` reports them.
    private static let unregistered = "\(APNSDelivery.message(forStatus: 410)) Unregistered"
    private static let timeout = "Failed to send push notification: The request timed out."

    private typealias Outcome = (success: Bool, error: String?)

    /// Runs the retry against scripted outcomes; returns the last outcome, the tries used and the waits.
    private func run(_ outcomes: [Outcome]) -> (success: Bool, error: String?, used: Int, attempts: [Int], waits: [TimeInterval]) {
        var attempts = [Int]()
        var waits = [TimeInterval]()
        var result: (Bool, String?, Int)?
        APNSFreshConnectionRetry.run(
            wait: { delay, next in
                waits.append(delay)
                next()
            },
            attempt: { number, done in
                attempts.append(number)
                let outcome = outcomes[number - 1]
                done(outcome.success, outcome.error)
            },
            completion: { result = ($0, $1, $2) }
        )
        return (result?.0 ?? false, result?.1, result?.2 ?? 0, attempts, waits)
    }

    @Test("the same token refused, then accepted on a later try: stops at the first success")
    func succeedsOnARetry() {
        let result = run([(false, Self.unregistered), (true, nil), (true, nil)])
        #expect(result.success)
        #expect(result.error == nil)
        #expect(result.used == 2)
        #expect(result.attempts == [1, 2])
        #expect(result.waits == [APNSFreshConnectionRetry.gap])
    }

    @Test("every try refused: three tries, about a second apart, and the refusal is handed on")
    func allRefused() {
        let refused: Outcome = (false, Self.unregistered)
        let result = run(Array(repeating: refused, count: 5))
        #expect(!result.success)
        #expect(result.used == 3)
        #expect(result.attempts == [1, 2, 3])
        #expect(result.waits == [1, 1])
        // Still a refusal, so the caller may go on to the other APNs environment.
        #expect(APNSFreshConnectionRetry.wasRefused(success: result.success, error: result.error))
    }

    @Test("nothing is sent again after an acceptance")
    func noRetryAfterAcceptance() {
        let result = run([(true, nil), (false, Self.unregistered)])
        #expect(result.success)
        #expect(result.attempts == [1])
        #expect(result.waits.isEmpty)
    }

    @Test("nothing is sent again after a timeout, where delivery is unknown")
    func noRetryAfterTimeout() {
        let result = run([(false, Self.unregistered), (false, Self.timeout), (true, nil)])
        #expect(!result.success)
        #expect(result.error == Self.timeout)
        #expect(result.attempts == [1, 2])
        // Not a refusal, so the caller sends nothing more either.
        #expect(!APNSFreshConnectionRetry.wasRefused(success: result.success, error: result.error))
    }

    @Test("only a refusal of the token counts as not delivered")
    func whatCountsAsRefused() {
        #expect(APNSFreshConnectionRetry.wasRefused(success: false, error: Self.unregistered))
        #expect(APNSFreshConnectionRetry.wasRefused(success: false, error: "\(APNSDelivery.message(forStatus: 400)) BadDeviceToken"))
        #expect(!APNSFreshConnectionRetry.wasRefused(success: true, error: nil))
        #expect(!APNSFreshConnectionRetry.wasRefused(success: true, error: Self.unregistered))
        #expect(!APNSFreshConnectionRetry.wasRefused(success: false, error: Self.timeout))
        #expect(!APNSFreshConnectionRetry.wasRefused(success: false, error: "Failed to get a valid HTTP response."))
        #expect(!APNSFreshConnectionRetry.wasRefused(success: false, error: "\(APNSDelivery.message(forStatus: 503)) "))
        #expect(!APNSFreshConnectionRetry.wasRefused(success: false, error: nil))
    }

    @Test("the log names the end of the token and Apple's time for a 410")
    func logDetails() {
        #expect(APNSDeliveryLog.sentTo(deviceToken: "0123456789abcdef", host: "api.sandbox.push.apple.com") == "token …89abcdef, host api.sandbox.push.apple.com")
        let since = APNSDeliveryLog.unregisteredSince(["reason": "Unregistered", "timestamp": 1_800_000_000_000])
        #expect(since == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(APNSDeliveryLog.unregisteredSince(["reason": "BadDeviceToken"]) == nil)
    }
}
