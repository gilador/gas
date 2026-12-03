import XCTest
import Foundation
@testable import UsageCore

final class UsageHistoryTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func limit(_ id: String, _ pct: Double, resetsAt: Date? = nil) -> UsageLimit {
        UsageLimit(id: id, label: id, percentUsed: pct, resetsAt: resetsAt, severity: .normal)
    }
    private func snap(_ limits: [UsageLimit], _ minutes: Double, status: FetchStatus = .ok,
                      provider: ProviderID = .claude) -> UsageSnapshot {
        UsageSnapshot(provider: provider, fetchedAt: at(minutes), limits: limits, status: status)
    }

    func testRecordsOneSamplePerLimitForOk() {
        var history = UsageHistory()
        history.record(snap([limit("session", 40, resetsAt: at(300)), limit("weekly_all", 10)], 0), now: at(0))
        XCTAssertEqual(history.samples(for: .claude, limitID: "session"),
                       [UsageSample(provider: .claude, limitID: "session", percentUsed: 40, resetsAt: at(300), at: at(0))])
        XCTAssertEqual(history.samples(for: .claude, limitID: "weekly_all").map(\.percentUsed), [10])
        XCTAssertTrue(history.samples(for: .openai, limitID: "session").isEmpty)
    }

    func testIgnoresSnapshotsThatAreNotOk() {
        var history = UsageHistory()
        for status: FetchStatus in [.stale(reason: "offline"), .error(message: "x"), .needsSignIn] {
            history.record(snap([limit("session", 40)], 0, status: status), now: at(0))
        }
        XCTAssertEqual(history, UsageHistory())
    }

    func testSkipsASnapshotThatIsNotNewer() {
        var history = UsageHistory()
        history.record(snap([limit("session", 40)], 5), now: at(5))
        history.record(snap([limit("session", 41)], 5), now: at(6))
        history.record(snap([limit("session", 42)], 4), now: at(6))
        XCTAssertEqual(history.samples(for: .claude, limitID: "session").map(\.percentUsed), [40])
    }

    func testKeepsSamplesWhenTheResetJitters() {
        var history = UsageHistory()
        history.record(snap([limit("session", 40, resetsAt: at(300))], 0), now: at(0))
        history.record(snap([limit("session", 42, resetsAt: at(301))], 5), now: at(5))
        XCTAssertEqual(history.samples(for: .claude, limitID: "session").map(\.percentUsed), [40, 42])
    }

    func testDropsSamplesWhenTheResetMoves() {
        var history = UsageHistory()
        history.record(snap([limit("session", 40, resetsAt: at(300))], 0), now: at(0))
        history.record(snap([limit("session", 42, resetsAt: at(310))], 5), now: at(5))
        XCTAssertEqual(history.samples(for: .claude, limitID: "session").map(\.percentUsed), [42])
    }

    func testDropsSamplesWhenThePercentFalls() {
        var history = UsageHistory()
        history.record(snap([limit("session", 40), limit("weekly_all", 10)], 0), now: at(0))
        history.record(snap([limit("session", 3), limit("weekly_all", 11)], 5), now: at(5))
        XCTAssertEqual(history.samples(for: .claude, limitID: "session").map(\.percentUsed), [3])
        XCTAssertEqual(history.samples(for: .claude, limitID: "weekly_all").map(\.percentUsed), [10, 11])
    }

    func testPrunesSamplesOlderThanAnHour() {
        var history = UsageHistory()
        history.record(snap([limit("session", 40)], 0), now: at(0))
        history.record(snap([limit("session", 41)], 30), now: at(30))
        history.record(snap([limit("session", 42)], 60), now: at(60))
        XCTAssertEqual(history.samples(for: .claude, limitID: "session").map(\.percentUsed), [40, 41, 42])
        history.record(snap([limit("session", 43)], 61), now: at(61))
        XCTAssertEqual(history.samples(for: .claude, limitID: "session").map(\.percentUsed), [41, 42, 43])
    }

    func testClockMovedBackDropsFutureSamples() {
        var history = UsageHistory()
        history.record(snap([limit("session", 40)], 120), now: at(120))
        history.record(snap([limit("session", 41)], 0), now: at(0))
        XCTAssertEqual(history.samples(for: .claude, limitID: "session").map(\.percentUsed), [41])
    }

    func testRateLimitPausesForSixHours() {
        var history = UsageHistory()
        history.record(snap([], 0, status: .rateLimited(until: at(15), wait: 900)), now: at(0))
        XCTAssertTrue(history.isFastSamplingPaused(.claude, now: at(1)))
        XCTAssertTrue(history.isFastSamplingPaused(.claude, now: at(359)))
        XCTAssertFalse(history.isFastSamplingPaused(.claude, now: at(360)))
        XCTAssertFalse(history.isFastSamplingPaused(.openai, now: at(1)))
    }

    func testRateLimitPauseCountsFromThe429NotFromOldData() {
        var history = UsageHistory()
        let merged = UsageSnapshot(provider: .claude, fetchedAt: at(0), limits: [limit("session", 40)],
                                   status: .rateLimited(until: at(115), wait: 900))
        history.record(merged, now: at(100))
        XCTAssertTrue(history.isFastSamplingPaused(.claude, now: at(459)))
        XCTAssertFalse(history.isFastSamplingPaused(.claude, now: at(460)))
    }

    func testRoundTripsThroughJSON() throws {
        var history = UsageHistory()
        history.record(snap([limit("session", 40, resetsAt: at(300))], 0), now: at(0))
        history.record(snap([], 1, status: .rateLimited(until: at(16), wait: 900), provider: .openai), now: at(1))
        let decoded = try JSONDecoder().decode(UsageHistory.self, from: JSONEncoder().encode(history))
        XCTAssertEqual(decoded, history)
    }
}
