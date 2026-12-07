import XCTest
@testable import UsageCore

final class AnalyticsCountersTests: XCTestCase {
    func testNeedsSignInMarksSignedOut() {
        var c = AnalyticsCounters()
        c.record(status: .needsSignIn, httpStatus: nil, for: .claude)
        XCTAssertEqual(c.signedOut, [.claude])
        XCTAssertTrue(c.errors.isEmpty)
    }

    func testKeychainDeniedMarksSignedOutAndCountsKeychain() {
        var c = AnalyticsCounters()
        c.record(status: .keychainDenied, httpStatus: nil, for: .claude)
        XCTAssertEqual(c.signedOut, [.claude])
        XCTAssertEqual(c.errors[.claude]?["keychain"], 1)
    }

    func testStaleSignInMarksSignedOut() {
        var c = AnalyticsCounters()
        c.record(status: .stale(reason: "x", fix: .signIn), httpStatus: nil, for: .claude)
        XCTAssertEqual(c.signedOut, [.claude])
        XCTAssertTrue(c.errors.isEmpty)
    }

    func testRateLimitedCounts() {
        var c = AnalyticsCounters()
        c.record(status: .rateLimited(until: Date(), wait: 60), httpStatus: 429, for: .claude)
        c.record(status: .rateLimited(until: Date(), wait: 60), httpStatus: 429, for: .claude)
        XCTAssertEqual(c.errors[.claude]?["rate_limited"], 2)
    }

    func testErrorWithStatusUsesCategory() {
        var c = AnalyticsCounters()
        c.record(status: .error(message: "m"), httpStatus: 500, for: .claude)
        c.record(status: .error(message: "m"), httpStatus: nil, for: .claude)
        XCTAssertEqual(c.errors[.claude]?["server_error"], 1)
        XCTAssertEqual(c.errors[.claude]?["network"], 1)
    }

    func testOkCountsNothing() {
        var c = AnalyticsCounters()
        c.record(status: .ok, httpStatus: 200, for: .claude)
        XCTAssertEqual(c, AnalyticsCounters())
    }

    func testErrorMessageNeverStored() {
        var c = AnalyticsCounters()
        c.record(status: .error(message: "MARKER-sk-ant-123"), httpStatus: nil, for: .claude)
        let text = String(decoding: c.encoded(), as: UTF8.self)
        XCTAssertFalse(text.contains("MARKER"))
    }

    func testCorruptDataDecodesEmpty() {
        XCTAssertEqual(AnalyticsCounters.decode(Data("nope".utf8)), AnalyticsCounters())
        XCTAssertEqual(AnalyticsCounters.decode(nil), AnalyticsCounters())
    }

    func testRoundTrip() {
        var c = AnalyticsCounters()
        c.menuOpens = 3
        c.record(status: .keychainDenied, httpStatus: nil, for: .claude)
        XCTAssertEqual(AnalyticsCounters.decode(c.encoded()), c)
    }

    func testErrorWith2xxStatusCountsOther() {
        var c = AnalyticsCounters()
        c.record(status: .error(message: "m"), httpStatus: 200, for: .claude)
        XCTAssertEqual(c.errors[.claude], ["other": 1])
    }

    func testStaleWithoutFixCountsNothing() {
        var c = AnalyticsCounters()
        c.record(status: .stale(reason: "x", fix: nil), httpStatus: nil, for: .claude)
        XCTAssertEqual(c, AnalyticsCounters())
    }

    func testDecodeDropsUnknownErrorCategories() {
        let json = #"{"errors":{"claude":{"server_error":2,"INJECTED":5,"ok":1}}}"#
        let c = AnalyticsCounters.decode(Data(json.utf8))
        XCTAssertEqual(c.errors[.claude], ["server_error": 2])
    }

    func testSubtractingRemovesSentAmountsOnly() {
        var current = AnalyticsCounters()
        current.menuOpens = 5
        current.starClicks = 1
        current.signedOut = [.claude, .openai]
        current.errors = [.claude: ["network": 3, "other": 1], .openai: ["network": 1]]
        var sent = AnalyticsCounters()
        sent.menuOpens = 3
        sent.starClicks = 4
        sent.signedOut = [.claude]
        sent.errors = [.claude: ["network": 3], .openai: ["network": 1]]
        let rest = current.subtracting(sent)
        XCTAssertEqual(rest.menuOpens, 2)
        XCTAssertEqual(rest.starClicks, 0)
        XCTAssertEqual(rest.signedOut, [.openai])
        XCTAssertEqual(rest.errors, [.claude: ["other": 1]])
    }
}
