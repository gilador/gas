import XCTest
@testable import UsageCore

final class RefreshCounterTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 10_000)
    private let offline = FetchStatus.stale(reason: "Network unavailable — retrying")

    private func snap(_ id: ProviderID, secondsAgo: TimeInterval, status: FetchStatus = .ok, numbers: Bool = true) -> UsageSnapshot {
        let limits = numbers ? [UsageLimit(id: "session", label: "Session (5h)", percentUsed: 20, resetsAt: nil, severity: .normal)] : []
        return UsageSnapshot(provider: id, fetchedAt: now.addingTimeInterval(-secondsAgo), limits: limits, status: status)
    }

    private func counter(_ rows: [UsageSnapshot], next: [ProviderID: TimeInterval] = [:]) -> RefreshCounter {
        RefreshCounter(rows: rows, nextRefresh: { next[$0].map(now.addingTimeInterval) })
    }

    func testProvidersRefreshedTogetherShareOneCounter() {
        let counter = counter([snap(.claude, secondsAgo: 120), snap(.gemini, secondsAgo: 120)], next: [.claude: 180, .gemini: 180])
        XCTAssertEqual(counter.ageText(now: now), "2m ago")
        XCTAssertEqual(counter.footerText(now: now), "Updated 2m ago · Next refresh in 3 mins")
    }

    func testTheCounterIsTheSmallestAgeAndTheSmallestCountdown() {
        let rows = [snap(.claude, secondsAgo: 240), snap(.openai, secondsAgo: 60), snap(.gemini, secondsAgo: 180)]
        let counter = counter(rows, next: [.claude: 60, .openai: 240, .gemini: 120])
        XCTAssertEqual(counter.updated, now.addingTimeInterval(-60))
        XCTAssertEqual(counter.next, now.addingTimeInterval(60))
        XCTAssertEqual(counter.footerText(now: now), "Updated 1m ago · Next refresh in 1 min")
    }

    func testTheCounterFollowsAProviderSampledAlone() {
        let counter = counter([snap(.claude, secondsAgo: 0), snap(.gemini, secondsAgo: 120)], next: [.claude: 120, .gemini: 240])
        XCTAssertEqual(counter.footerText(now: now), "Updated now · Next refresh in 2 mins")
    }

    func testARowWithAProblemNeverSetsTheCounterWhileAnotherIsGood() {
        let limited = snap(.xai, secondsAgo: 30, status: .rateLimited(until: now.addingTimeInterval(10), wait: 900))
        let signedOut = snap(.gemini, secondsAgo: 0, status: .needsSignIn, numbers: false)
        let counter = counter([snap(.claude, secondsAgo: 60), limited, signedOut], next: [.claude: 240, .xai: 10, .gemini: 5])
        XCTAssertEqual(counter.footerText(now: now), "Updated 1m ago · Next refresh in 4 mins")
    }

    func testWithoutAGoodRowTheNewestNumbersStillShownSetTheCounter() {
        let signedOut = snap(.gemini, secondsAgo: 0, status: .needsSignIn, numbers: false)
        let claude = snap(.claude, secondsAgo: 3600, status: offline)
        let openai = snap(.openai, secondsAgo: 300, status: offline)
        XCTAssertEqual(counter([claude, signedOut]).ageText(now: now), "1h ago")
        XCTAssertEqual(counter([claude, openai, signedOut], next: [.claude: 240, .openai: 180, .gemini: 60]).footerText(now: now),
                       "Updated 5m ago · Next refresh in 3 mins")
    }

    func testWithoutAnyNumbersThereIsNoAgeOnlyTheNextRefresh() {
        let rows = [snap(.claude, secondsAgo: 0, status: .needsSignIn, numbers: false),
                    snap(.xai, secondsAgo: 0, status: .error(message: "HTTP 500"), numbers: false)]
        let counter = counter(rows, next: [.claude: 240, .xai: 540])
        XCTAssertNil(counter.ageText(now: now))
        XCTAssertEqual(counter.footerText(now: now), "Next refresh in 4 mins")
    }

    func testNoRowsMeansNoLine() {
        XCTAssertNil(counter([]).footerText(now: now))
        XCTAssertEqual(counter([snap(.claude, secondsAgo: 60)]).footerText(now: now), "Updated 1m ago")
    }
}
