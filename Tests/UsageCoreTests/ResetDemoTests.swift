import XCTest
@testable import UsageCore

final class ResetDemoTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func snapshot(_ provider: ProviderID = .openai, resets: ResetSummary? = nil) -> UsageSnapshot {
        UsageSnapshot(provider: provider, fetchedAt: now,
                      limits: [UsageLimit(id: "session", label: "Session (5h)", percentUsed: 20, resetsAt: nil, severity: .normal)],
                      status: .ok, resets: resets)
    }

    func testAnySetValueIsTheDemo() {
        for (value, count) in [("1", 1), ("2", 2), ("7", 1), ("", 1), ("off", 1)] {
            let demo = ResetDemo(environment: ["GAS_DEBUG_RESETS": value], now: now)
            XCTAssertEqual(demo?.apply(to: snapshot()).resets?.available, count, value)
        }
        XCTAssertNil(ResetDemo(environment: ["GAS_DEBUG_DEMO": "1"], now: now))
    }

    func testCodexGetsTheDemoResetsAndKeepsTheRest() {
        let real = snapshot(resets: ResetSummary(available: 5, items: [], accountTag: "real"))
        let shown = ResetDemo(count: 2, now: now).apply(to: real)
        XCTAssertEqual(shown.resets, ResetSummary(available: 2, items: [
            ResetItem(kind: nil, expiresAt: now.addingTimeInterval(4 * 86_400)),
            ResetItem(kind: nil, expiresAt: now.addingTimeInterval(11 * 86_400))
        ], accountTag: "demo"))
        XCTAssertEqual(UsageSnapshot(provider: shown.provider, fetchedAt: shown.fetchedAt, limits: shown.limits,
                                     status: shown.status, resets: real.resets), real)
    }

    func testOtherProvidersAreNotTouched() {
        for provider in [ProviderID.claude, .xai] {
            XCTAssertEqual(ResetDemo(count: 1, now: now).apply(to: snapshot(provider)), snapshot(provider))
        }
    }

    func testEachUseLowersTheCountAndNeverBelowZero() async {
        let demo = ResetDemo(count: 1, now: now, delay: 0)
        for _ in 0..<2 {
            let outcome = await demo.consume(idempotencyKey: UUID(), expectedAccountTag: "demo", timeout: 1)
            XCTAssertEqual(outcome, .reset)
            XCTAssertEqual(demo.apply(to: snapshot()).resets?.available, 0)
        }
        let details = await demo.details(expectedAccountTag: "demo", timeout: 1)
        XCTAssertNil(details)
    }

    func testItsCenterShowsANewResetAndUsesTheDemo() async {
        let demo = ResetDemo(count: 2, now: now, delay: 0)
        let center = demo.makeCenter(clock: { [now] in now })
        let shown = demo.apply(to: snapshot())
        center.received(shown)
        _ = await center.announce(ResetDemo.arrival, in: shown)
        XCTAssertTrue(center.state(for: shown).glows)
        XCTAssertEqual(center.state(for: shown).button, .ready)
        let use = await center.use(shown)
        XCTAssertEqual(use, ResetUse(outcome: .reset, needsRefresh: true))
        XCTAssertEqual(demo.apply(to: snapshot()).resets?.available, 1)
    }
}
