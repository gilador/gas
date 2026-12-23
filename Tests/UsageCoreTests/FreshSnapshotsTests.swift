import XCTest
@testable import UsageCore

final class FreshSnapshotsTests: XCTestCase {
    private let limit = UsageLimit(id: "session", label: "Session", percentUsed: 10, resetsAt: nil, severity: .normal)

    private func snapshot(_ available: Int, at seconds: TimeInterval, status: FetchStatus = .ok) -> UsageSnapshot {
        UsageSnapshot(provider: .openai, fetchedAt: Date(timeIntervalSince1970: seconds),
                      limits: status == .ok ? [limit] : [], status: status,
                      resets: status == .ok ? ResetSummary(available: available, items: [], accountTag: "a") : nil)
    }

    private func refresh(_ board: UsageBoard, _ answer: UsageSnapshot, at now: TimeInterval) async -> UsageBoard {
        await UsageRefresher.refresh(board, providers: [StubUsageProvider(id: .openai, result: .success(answer), minimumInterval: 270)],
                                     now: Date(timeIntervalSince1970: now))
    }

    func testAGoodFetchIsFresh() async {
        let loaded = UsageBoard(snapshots: [snapshot(0, at: 100)])
        let updated = await refresh(loaded, snapshot(1, at: 1000), at: 1000)
        XCTAssertEqual(updated.freshSnapshots(since: loaded).map(\.resets?.available), [1])
        XCTAssertEqual(updated.freshSnapshots(since: UsageBoard()).count, 1)
    }

    func testASnapshotKeptAfterAFailedFetchIsNotFresh() async {
        let loaded = UsageBoard(snapshots: [snapshot(1, at: 100)])
        let updated = await refresh(loaded, snapshot(0, at: 1000, status: .stale(reason: "offline")), at: 1000)
        XCTAssertEqual(updated.snapshot(for: .openai)?.resets?.available, 1)
        XCTAssertEqual(updated.freshSnapshots(since: loaded), [])
    }

    func testASnapshotFromDiskThatWasNotDueIsNotFresh() async {
        var loaded = UsageBoard(snapshots: [snapshot(1, at: 100)])
        loaded.markRequested(.openai, at: Date(timeIntervalSince1970: 100))
        let updated = await refresh(loaded, snapshot(2, at: 110), at: 110)
        XCTAssertEqual(updated.freshSnapshots(since: loaded), [])
    }
}
