import XCTest
@testable import UsageCore

final class ResetArrivalEvaluatorTests: XCTestCase {
    private func snapshot(_ available: Int?, items: [ResetItem] = [],
                          provider: ProviderID = .openai) -> UsageSnapshot {
        UsageSnapshot(provider: provider, fetchedAt: Date(timeIntervalSince1970: 0), limits: [], status: .ok,
                      resets: available.map { ResetSummary(available: $0, items: items, accountTag: nil) })
    }

    private func arrives(_ available: Int?, _ state: inout NotificationState) -> Bool {
        ResetArrivalEvaluator.evaluate(snapshot(available), state: &state) != nil
    }

    func testFirstSightIsSilent() {
        var state = NotificationState()
        XCTAssertFalse(arrives(2, &state))
        XCTAssertEqual(state.fired["openai#resets"], 2)
    }

    func testZeroToOneNotifiesOnce() {
        var state = NotificationState()
        XCTAssertFalse(arrives(0, &state))
        XCTAssertEqual(ResetArrivalEvaluator.evaluate(snapshot(1), state: &state),
                       ResetArrival(provider: .openai, kind: nil, expiresAt: nil))
        XCTAssertFalse(arrives(1, &state))
    }

    func testAnotherRiseNotifiesAgain() {
        var state = NotificationState()
        XCTAssertFalse(arrives(1, &state))
        XCTAssertTrue(arrives(2, &state))
    }

    func testDropIsSilentAndTheNextRiseNotifies() {
        var state = NotificationState()
        XCTAssertFalse(arrives(2, &state))
        XCTAssertFalse(arrives(1, &state))
        XCTAssertTrue(arrives(2, &state))
    }

    func testMissingCountKeepsTheStoredOne() {
        var state = NotificationState()
        XCTAssertFalse(arrives(1, &state))
        XCTAssertFalse(arrives(nil, &state))
        XCTAssertEqual(state.fired["openai#resets"], 1)
        XCTAssertFalse(arrives(1, &state))
    }

    func testProvidersAreCountedApart() {
        var state = NotificationState()
        XCTAssertFalse(arrives(0, &state))
        XCTAssertNil(ResetArrivalEvaluator.evaluate(snapshot(1, provider: .claude), state: &state))
        XCTAssertTrue(arrives(1, &state))
    }

    func testArrivalDescribesTheItemThatExpiresLast() {
        var state = NotificationState()
        XCTAssertFalse(arrives(0, &state))
        let later = Date(timeIntervalSince1970: 2_000)
        let items = [ResetItem(kind: "undated", expiresAt: nil),
                     ResetItem(kind: "newest", expiresAt: later),
                     ResetItem(kind: "older", expiresAt: Date(timeIntervalSince1970: 1_000))]
        XCTAssertEqual(ResetArrivalEvaluator.evaluate(snapshot(3, items: items), state: &state),
                       ResetArrival(provider: .openai, kind: "newest", expiresAt: later))
    }

    func testDatelessItemsGiveTheFirstKind() {
        var state = NotificationState()
        XCTAssertFalse(arrives(0, &state))
        let items = [ResetItem(kind: "first", expiresAt: nil), ResetItem(kind: "second", expiresAt: nil)]
        XCTAssertEqual(ResetArrivalEvaluator.evaluate(snapshot(2, items: items), state: &state),
                       ResetArrival(provider: .openai, kind: "first", expiresAt: nil))
    }

    private func arrives(_ available: Int, account: String?, _ state: inout NotificationState) -> Bool {
        let summary = ResetSummary(available: available, items: [], accountTag: account)
        let reading = UsageSnapshot(provider: .openai, fetchedAt: Date(timeIntervalSince1970: 0), limits: [],
                                    status: .ok, resets: summary)
        return ResetArrivalEvaluator.evaluate(reading, state: &state) != nil
    }

    func testAnotherAccountIsAFirstSight() {
        var state = NotificationState()
        XCTAssertFalse(arrives(1, account: "a", &state))
        XCTAssertFalse(arrives(3, account: "b", &state))
        XCTAssertEqual(state.fired["openai#resets#a"], 1)
        XCTAssertEqual(state.fired["openai#resets#b"], 3)
    }

    func testSwitchingBackComparesAgainstThatAccount() {
        var state = NotificationState()
        XCTAssertFalse(arrives(1, account: "a", &state))
        XCTAssertFalse(arrives(3, account: "b", &state))
        XCTAssertTrue(arrives(2, account: "a", &state))
        XCTAssertFalse(arrives(2, account: "a", &state))
    }

    func testSnapshotWithoutATagUsesTheProviderKey() {
        var state = NotificationState()
        XCTAssertFalse(arrives(1, account: nil, &state))
        XCTAssertEqual(state.fired, ["openai#resets": 1])
    }

    func testStateSurvivesEncodeAndDecode() throws {
        var state = NotificationState()
        XCTAssertFalse(arrives(1, &state))
        var restored = try JSONDecoder().decode(NotificationState.self, from: JSONEncoder().encode(state))
        XCTAssertFalse(arrives(1, &restored))
        XCTAssertTrue(arrives(2, &restored))
    }
}
