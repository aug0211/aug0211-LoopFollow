// LoopFollow
// APNSDeliveryLogTests.swift

import Foundation
@testable import LoopFollow
import Testing

struct APNSDeliveryLogTests {
    @Test("the log names the end of the token and Apple's time for a 410")
    func logDetails() {
        #expect(APNSDeliveryLog.sentTo(deviceToken: "0123456789abcdef", host: "api.sandbox.push.apple.com") == "token …89abcdef, host api.sandbox.push.apple.com")
        let since = APNSDeliveryLog.unregisteredSince(["reason": "Unregistered", "timestamp": 1_800_000_000_000])
        #expect(since == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(APNSDeliveryLog.unregisteredSince(["reason": "BadDeviceToken"]) == nil)
    }
}
