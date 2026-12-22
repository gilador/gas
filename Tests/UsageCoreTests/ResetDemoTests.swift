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
        for (value, count): (String, Int?) in [("1", 1), ("2", 2), ("7", 1), ("", 1), ("off", 1), ("0", nil)] {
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
            let outcome = await demo.client(for: .openai).consume(idempotencyKey: UUID(), expectedAccountTag: "demo", timeout: 1)
            XCTAssertEqual(outcome, .reset)
            XCTAssertEqual(demo.apply(to: snapshot()).resets?.available, 0)
        }
        let details = await demo.client(for: .openai).details(expectedAccountTag: "demo", timeout: 1)
        XCTAssertNil(details)
    }

    func testItsCenterShowsANewResetAndUsesTheDemo() async {
        let demo = ResetDemo(count: 2, now: now, delay: 0)
        let center = demo.makeCenter(clock: { [now] in now })
        let shown = demo.apply(to: snapshot())
        center.received(shown)
        _ = await center.announce(ResetDemo.arrival(for: .openai), in: shown)
        XCTAssertTrue(center.state(for: shown).glows)
        XCTAssertEqual(center.state(for: shown).button, .ready)
        let use = await center.use(shown)
        XCTAssertEqual(use, ResetUse(outcome: .reset, needsRefresh: true))
        XCTAssertEqual(demo.apply(to: snapshot()).resets?.available, 1)
    }

    func testAZeroCountHidesTheRealCodexResets() {
        let real = snapshot(resets: ResetSummary(available: 5, items: [], accountTag: "real"))
        XCTAssertNil(ResetDemo(count: 0, now: now).apply(to: real).resets)
    }

    func testAnAddedClaudeResetShowsOnClaudeOnly() {
        let demo = ResetDemo(count: 0, now: now)
        demo.add(to: .claude)
        let center = demo.makeCenter(clock: { [now] in now })
        XCTAssertEqual(center.state(for: demo.apply(to: snapshot(.claude))).countText, "1")
        XCTAssertEqual(center.state(for: demo.apply(to: snapshot(.claude))).button, .ready)
        XCTAssertNil(center.state(for: demo.apply(to: snapshot())).countText)
        XCTAssertNil(demo.apply(to: snapshot(.xai)).resets)
    }

    func testTwoAddsShowMoreThanOne() {
        let demo = ResetDemo(count: 0, now: now)
        demo.add(to: .claude)
        demo.add(to: .claude)
        let shown = demo.apply(to: snapshot(.claude))
        XCTAssertEqual(demo.makeCenter(clock: { [now] in now }).state(for: shown).countText, "1+")
        XCTAssertEqual(shown.resets?.items.map(\.expiresAt),
                       [now.addingTimeInterval(4 * 86_400), now.addingTimeInterval(11 * 86_400)])
    }

    func testAUseOnClaudeLowersOnlyClaude() async {
        let demo = ResetDemo(count: 1, now: now, delay: 0)
        demo.add(to: .claude)
        let center = demo.makeCenter(clock: { [now] in now })
        let shown = demo.apply(to: snapshot(.claude))
        center.received(shown)
        let use = await center.use(shown)
        XCTAssertEqual(use, ResetUse(outcome: .reset, needsRefresh: true))
        XCTAssertEqual(demo.apply(to: snapshot(.claude)).resets?.available, 0)
        XCTAssertEqual(demo.apply(to: snapshot()).resets?.available, 1)
    }

    func testOnlyTheDemoOffersClaudeAReset() {
        let center = ResetCenter(store: ResetAttemptStore(fileURL: nil), clock: { [now] in now }, makeClient: { _ in nil })
        let claude = snapshot(.claude, resets: ResetSummary(available: 1, items: [], accountTag: "real"))
        center.received(claude)
        XCTAssertEqual(center.state(for: claude).button, .hidden)
    }
}
