// LoopFollow
// DexcomBannerTests.swift

@testable import LoopFollow
import Testing

struct DexcomBannerTests {
    @Test func singleFailureWaits() {
        #expect(!BannerManager.shouldShowDexcomFailure(count: 1, failingFor: 0))
        #expect(!BannerManager.shouldShowDexcomFailure(count: 1, failingFor: 9 * 60))
    }

    @Test func repeatedOrLastingFailureShows() {
        #expect(BannerManager.shouldShowDexcomFailure(count: 2, failingFor: 60))
        #expect(BannerManager.shouldShowDexcomFailure(count: 1, failingFor: 10 * 60))
    }
}
