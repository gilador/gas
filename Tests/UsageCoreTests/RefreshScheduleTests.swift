import Foundation
import XCTest
@testable import UsageCore

final class RefreshScheduleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 10_000)

    private func provider(_ id: ProviderID) -> CountingUsageProvider {
        CountingUsageProvider(id: id, result: .success(
            UsageSnapshot(provider: id, fetchedAt: now, limits: [], status: .ok)),
            minimumInterval: 270)
    }

    private func requested(_ secondsAgo: [ProviderID: TimeInterval], snapshots: [UsageSnapshot] = []) -> UsageBoard {
        var board = UsageBoard(snapshots: snapshots)
        for (id, seconds) in secondsAgo { board.markRequested(id, at: now.addingTimeInterval(-seconds)) }
        return board
    }

    private func limited(_ id: ProviderID, for wait: TimeInterval) -> UsageSnapshot {
        UsageSnapshot(provider: id, fetchedAt: now, limits: [], status: .rateLimited(until: now.addingTimeInterval(wait), wait: 900))
    }

    private var all: [CountingUsageProvider] { ProviderID.displayOrder.map { provider($0) } }

    private func manualDate(_ board: UsageBoard) -> Date? {
        UsageRefresher.nextRefreshDate(board, providers: all, now: now, manual: true)
    }

    func testAManualRefreshAfterTheDebounceFetchesEveryProvider() async {
        let providers = all
        _ = await UsageRefresher.refresh(requested([.claude: 61, .openai: 61, .xai: 61, .gemini: 61]), providers: providers,
                                         now: now, manual: true)
        XCTAssertEqual(providers.map(\.calls), [1, 1, 1, 1])
    }

    func testAManualRefreshInsideTheDebounceOfOneProviderFetchesNone() async {
        let providers = all
        let board = requested([.claude: 20, .openai: 200, .xai: 200])
        _ = await UsageRefresher.refresh(board, providers: providers, now: now, manual: true)
        XCTAssertEqual(providers.map(\.calls), [0, 0, 0, 0])
        XCTAssertEqual(manualDate(board), now.addingTimeInterval(40))
    }

    func testAfterAManualRefreshEveryProviderIsDueAtTheSameMoment() async {
        let providers = all
        let board = await UsageRefresher.refresh(requested([.claude: 61, .openai: 120, .xai: 200, .gemini: 290]),
                                                 providers: providers, now: now, manual: true)
        XCTAssertEqual(Set(providers.map { UsageRefresher.nextRequestDate(board, provider: $0, now: now) }),
                       [now.addingTimeInterval(270)])
    }

    func testARateLimitedProviderIsSkippedWhileTheOthersRefresh() async {
        let providers = all
        let board = requested([.claude: 61, .openai: 61, .xai: 61, .gemini: 61], snapshots: [limited(.xai, for: 600)])
        XCTAssertEqual(manualDate(board), now)
        _ = await UsageRefresher.refresh(board, providers: providers, now: now, manual: true)
        XCTAssertEqual(providers.filter { $0.calls == 0 }.map(\.id), [.xai])
    }

    func testManualRefreshWaitsForTheFirstRateLimitWhenEveryProviderHasOne() {
        let waits: [ProviderID: TimeInterval] = [.claude: 900, .openai: 300, .xai: 600, .gemini: 700]
        XCTAssertEqual(manualDate(requested([:], snapshots: waits.map { limited($0.key, for: $0.value) })), now.addingTimeInterval(300))
    }

    func testAProviderTheUserActedOnIsFetchedAloneInsideTheDebounce() async {
        let providers = all
        _ = await UsageRefresher.refresh(requested([.claude: 20, .openai: 20, .xai: 20]), providers: providers,
                                         now: now, manual: true, asking: [.gemini])
        XCTAssertEqual(providers.filter { $0.calls == 1 }.map(\.id), [.gemini])
    }

    func testAProviderTheUserActedOnKeepsItsOwnDebounce() async {
        let providers = all
        _ = await UsageRefresher.refresh(requested([.claude: 20, .openai: 20, .xai: 20, .gemini: 30]), providers: providers,
                                         now: now, manual: true, asking: [.gemini])
        XCTAssertEqual(providers.map(\.calls), [0, 0, 0, 0])
    }

    func testANewSignInSkipsOnlyItsOwnDebounce() async {
        let providers = all
        _ = await UsageRefresher.refresh(requested([.claude: 5, .openai: 20, .xai: 20, .gemini: 30]), providers: providers,
                                         now: now, manual: true, asking: [.claude], signedIn: [.claude])
        XCTAssertEqual(providers.filter { $0.calls == 1 }.map(\.id), [.claude])
    }

    func testANewSignInWaitsOutARateLimit() async {
        let providers = all
        let board = requested([.claude: 5], snapshots: [limited(.claude, for: 600)])
        _ = await UsageRefresher.refresh(board, providers: providers, now: now, manual: true, asking: [.claude], signedIn: [.claude])
        XCTAssertEqual(providers.first { $0.id == .claude }?.calls, 0)
    }

    func testActingOnAProviderAfterTheDebounceFetchesEveryProvider() async {
        let providers = all
        _ = await UsageRefresher.refresh(requested([.claude: 299, .openai: 299, .xai: 299]), providers: providers,
                                         now: now, manual: true, asking: [.gemini])
        XCTAssertEqual(providers.map(\.calls), [1, 1, 1, 1])
    }

    func testActingOnAProviderLeavesOutOnlyDataYoungerThanTheDebounce() async {
        let providers = all
        _ = await UsageRefresher.refresh(requested([.claude: 10, .openai: 250, .xai: 100]), providers: providers,
                                         now: now, manual: true, asking: [.gemini])
        XCTAssertEqual(providers.map(\.calls), [0, 1, 1, 1])
    }

    func testAProviderTheUserActedOnWaitsOutItsRateLimit() async {
        let providers = all
        let board = requested([.claude: 20, .openai: 20, .xai: 20, .gemini: 200], snapshots: [limited(.gemini, for: 600)])
        _ = await UsageRefresher.refresh(board, providers: providers, now: now, manual: true, asking: [.gemini])
        XCTAssertEqual(providers.map(\.calls), [0, 0, 0, 0])
    }

    func testARequestStampedInTheFutureHoldsBackOnlyItsOwnProvider() async {
        let providers = all
        let board = requested([.claude: -3600, .openai: 90, .xai: 90, .gemini: 90])
        XCTAssertNil(UsageRefresher.manualWaitEnd(board, providers: providers, now: now))
        XCTAssertEqual(manualDate(board), now)
        _ = await UsageRefresher.refresh(board, providers: providers, now: now, manual: true)
        XCTAssertEqual(providers.map(\.calls), [0, 1, 1, 1])
    }

    func testAnUrgentProviderIsSampledAloneAndThenHoldsBackAClick() async {
        let providers = all
        let board = await UsageRefresher.refresh(requested([.claude: 120, .openai: 120, .xai: 120, .gemini: 120]),
                                                 providers: providers, now: now, urgent: [.claude])
        XCTAssertEqual(providers.filter { $0.calls == 1 }.map(\.id), [.claude])
        XCTAssertEqual(UsageRefresher.nextRefreshDate(board, providers: providers, now: now, manual: true), now.addingTimeInterval(60))
    }

    func testTheManualWaitEndsWithTheLatestRequestAndIgnoresRateLimits() {
        XCTAssertNil(UsageRefresher.manualWaitEnd(UsageBoard(), providers: all, now: now))
        XCTAssertNil(UsageRefresher.manualWaitEnd(requested([.claude: 60, .openai: 90]), providers: all, now: now))
        XCTAssertNil(UsageRefresher.manualWaitEnd(requested([:], snapshots: [limited(.claude, for: 900)]), providers: all, now: now))
        XCTAssertEqual(UsageRefresher.manualWaitEnd(requested([.claude: 120, .openai: 20, .xai: 30]), providers: all, now: now),
                       now.addingTimeInterval(40))
        XCTAssertNil(UsageRefresher.manualWaitEnd(requested([.openai: 20]), providers: [provider(.claude)], now: now))
    }

    func testReconnectKeepsTheAutomaticRequestFloor() async {
        var board = UsageBoard()
        board.markRequested(.openai, at: now.addingTimeInterval(-30))
        let codex = provider(.openai)
        let date = UsageRefresher.nextRequestDate(board, provider: codex, now: now)
        XCTAssertEqual(date, now.addingTimeInterval(240))
        _ = await UsageRefresher.refresh(board, providers: [codex], now: now)
        XCTAssertEqual(codex.calls, 0)
        _ = await UsageRefresher.refresh(board, providers: [codex], now: date)
        XCTAssertEqual(codex.calls, 1)
    }

    func testRateLimitWaitSurvivesAReconnectAndManualRefresh() async {
        var board = UsageBoard(snapshots: [
            UsageSnapshot(provider: .openai, fetchedAt: now, limits: [],
                          status: .rateLimited(until: now.addingTimeInterval(900), wait: 900))
        ])
        board.markRequested(.openai, at: now)
        let codex = provider(.openai)
        for manual in [false, true] {
            let date = UsageRefresher.nextRequestDate(board, provider: codex, now: now, manual: manual)
            XCTAssertEqual(date, now.addingTimeInterval(900))
            let calls = codex.calls
            _ = await UsageRefresher.refresh(board, providers: [codex], now: now, manual: manual)
            XCTAssertEqual(codex.calls, calls)
            _ = await UsageRefresher.refresh(board, providers: [codex], now: date, manual: manual)
        }
        XCTAssertEqual(codex.calls, 2)
    }

    func testRateLimitEndingBeforeTheRequestFloorStillWaitsForTheFloor() {
        var board = UsageBoard(snapshots: [
            UsageSnapshot(provider: .openai, fetchedAt: now, limits: [],
                          status: .rateLimited(until: now.addingTimeInterval(10), wait: 10))
        ])
        board.markRequested(.openai, at: now)
        XCTAssertEqual(UsageRefresher.nextRequestDate(board, provider: provider(.openai), now: now),
                       now.addingTimeInterval(270))
    }

    func testNoEnabledProvidersHaveNoRefreshDeadline() {
        XCTAssertNil(UsageRefresher.nextRefreshDate(UsageBoard(), providers: [], now: now, manual: true))
    }
}
