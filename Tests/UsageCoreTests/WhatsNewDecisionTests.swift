import XCTest
@testable import UsageCore

final class WhatsNewDecisionTests: XCTestCase {
    func testFreshInstallNeverShows() {
        XCTAssertFalse(WhatsNewDecision.shouldShow(lastSeen: nil, latest: 1, freshInstall: true))
        XCTAssertFalse(WhatsNewDecision.shouldShow(lastSeen: 0, latest: 2, freshInstall: true))
    }

    func testExistingInstallWithNothingStoredShows() {
        XCTAssertTrue(WhatsNewDecision.shouldShow(lastSeen: nil, latest: 1, freshInstall: false))
    }

    func testOlderRevisionShows() {
        XCTAssertTrue(WhatsNewDecision.shouldShow(lastSeen: 1, latest: 2, freshInstall: false))
    }

    func testSeenRevisionDoesNotShow() {
        XCTAssertFalse(WhatsNewDecision.shouldShow(lastSeen: 2, latest: 2, freshInstall: false))
        XCTAssertFalse(WhatsNewDecision.shouldShow(lastSeen: 3, latest: 2, freshInstall: false))
    }

    func testPrivacyShowsWhenNeverSeen() {
        XCTAssertTrue(PrivacyNoticeDecision.shouldShow(lastSeen: nil, latest: 1))
    }

    func testPrivacyHiddenWhenSeenCurrent() {
        XCTAssertFalse(PrivacyNoticeDecision.shouldShow(lastSeen: 1, latest: 1))
    }

    func testPrivacyShowsAfterRevisionBump() {
        XCTAssertTrue(PrivacyNoticeDecision.shouldShow(lastSeen: 1, latest: 2))
    }
}
