import XCTest
import Foundation
@testable import UsageCore

final class ResetSummaryTests: XCTestCase {
    private func fetch(_ data: Data) async throws -> UsageSnapshot {
        let auth = CodexAuth(accessToken: "tok", accountID: "acct-1", expiresAt: Date().addingTimeInterval(3600))
        let provider = OpenAIUsageProvider(authReader: StubCodexAuthReader(result: .success(auth)),
                                           httpClient: SpyHTTPClient(data: data, statusCode: 200),
                                           baseURL: URL(string: "https://chatgpt.com")!)
        return try await provider.fetch().snapshot
    }

    private let limit = UsageLimit(id: "session", label: "Session", percentUsed: 10,
                                   resetsAt: nil, severity: .normal)

    func testCountText() {
        XCTAssertNil(ResetCountText.text(for: 0))
        XCTAssertEqual(ResetCountText.text(for: 1), "1")
        XCTAssertEqual(ResetCountText.text(for: 2), "1+")
        XCTAssertEqual(ResetCountText.text(for: 7), "1+")
        XCTAssertNil(ResetCountText.text(for: -1))
    }

    func testOpenAIFixtureMapsAvailableCount() async throws {
        let none = try await fetch(Fixtures.data("openai_usage_response"))
        XCTAssertEqual(none.resets?.available, 0)

        let two = try await fetch(Fixtures.data("openai_usage_response_reset"))
        XCTAssertEqual(two.resets?.available, 2)
        XCTAssertEqual(two.resets?.items, [])
        XCTAssertEqual(two.resets?.accountTag,
                       ResetSummary.accountTag(for: "00000000-0000-4000-8000-000000000000"))
    }

    func testAccountTagIsTheStartOfTheSHA256() {
        XCTAssertEqual(ResetSummary.accountTag(for: "abc"), "ba7816bf8f01cfea")
    }

    func testResponseWithoutTheFieldHasNoSummary() async throws {
        let snapshot = try await fetch(Data(#"{"rate_limit":null}"#.utf8))
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertNil(snapshot.resets)
    }

    func testWrongTypeInResetCreditsKeepsLimits() async throws {
        let limits = #""rate_limit":{"primary_window":{"used_percent":32,"limit_window_seconds":18000}}"#
        for credits in [#""soon""#, #"{"available_count":"2"}"#] {
            let snapshot = try await fetch(Data("{\(limits),\"rate_limit_reset_credits\":\(credits)}".utf8))
            XCTAssertEqual(snapshot.status, .ok, credits)
            XCTAssertEqual(snapshot.limits.map(\.id), ["session"], credits)
            XCTAssertNil(snapshot.resets, credits)
        }
    }

    func testWrongTypeInAccountIDKeepsLimitsAndCount() async throws {
        let limits = #""rate_limit":{"primary_window":{"used_percent":32,"limit_window_seconds":18000}}"#
        let credits = #""rate_limit_reset_credits":{"available_count":2}"#
        for accountID in ["5", "{}"] {
            let snapshot = try await fetch(Data("{\(limits),\(credits),\"account_id\":\(accountID)}".utf8))
            XCTAssertEqual(snapshot.status, .ok, accountID)
            XCTAssertEqual(snapshot.limits.map(\.id), ["session"], accountID)
            XCTAssertEqual(snapshot.resets, ResetSummary(available: 2, items: [], accountTag: nil), accountID)
        }
    }

    func testNegativeCountHasNoSummary() async throws {
        let snapshot = try await fetch(Data(#"{"rate_limit_reset_credits":{"available_count":-1}}"#.utf8))
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertNil(snapshot.resets)
    }

    func testSummaryWithoutAnAccountIDHasNoTag() async throws {
        let snapshot = try await fetch(Data(#"{"rate_limit_reset_credits":{"available_count":1}}"#.utf8))
        XCTAssertEqual(snapshot.resets, ResetSummary(available: 1, items: [], accountTag: nil))
    }

    func testFirstExpiryIsTheEarliestStillAhead() {
        let soon = Date().addingTimeInterval(3600)
        let summary = ResetSummary(available: 3, items: [
            ResetItem(kind: nil, expiresAt: Date().addingTimeInterval(-3600)),
            ResetItem(kind: nil, expiresAt: soon.addingTimeInterval(3600)),
            ResetItem(kind: nil, expiresAt: soon),
            ResetItem(kind: nil, expiresAt: nil)
        ], accountTag: nil)
        XCTAssertEqual(summary.firstExpiry, soon)
        XCTAssertNil(ResetSummary(available: 0, items: [], accountTag: nil).firstExpiry)
    }

    func testOldBoardWithoutResetsDecodes() throws {
        let old = UsageSnapshot(provider: .openai, fetchedAt: Date(timeIntervalSince1970: 1000),
                                limits: [limit], status: .ok)
        var board = UsageBoard()
        board.replace(old)
        let data = try JSONEncoder().encode(board)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("resets\""))
        let loaded = try JSONDecoder().decode(UsageBoard.self, from: data)
        XCTAssertEqual(loaded.snapshot(for: .openai), old)
        XCTAssertNil(loaded.snapshot(for: .openai)?.resets)
    }

    func testEncodedSummaryNeverContainsTheAccountTag() throws {
        let resets = ResetSummary(available: 2, items: [], accountTag: "0123456789abcdef")
        let snapshot = UsageSnapshot(provider: .openai, fetchedAt: Date(timeIntervalSince1970: 1000),
                                     limits: [limit], status: .ok, resets: resets)
        let data = try JSONEncoder().encode(UsageBoard(snapshots: [snapshot]))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("0123456789abcdef"))
        let loaded = try JSONDecoder().decode(UsageBoard.self, from: data).snapshot(for: .openai)?.resets
        XCTAssertNil(loaded?.accountTag)
        XCTAssertEqual(loaded?.available, 2)
    }

    func testMergingLastGoodKeepsResets() {
        let resets = ResetSummary(available: 2, items: [], accountTag: "tag")
        let good = UsageSnapshot(provider: .openai, fetchedAt: Date(), limits: [limit],
                                 status: .ok, resets: resets)
        let failed = UsageSnapshot(provider: .openai, fetchedAt: Date(), limits: [],
                                   status: .error(message: "Fetch failed"))
        XCTAssertEqual(failed.mergingLastGood(previous: good).resets, resets)
    }

    func testRateLimitedRefreshKeepsResets() async {
        let resets = ResetSummary(available: 1, items: [], accountTag: "tag")
        var board = UsageBoard()
        board.replace(UsageSnapshot(provider: .openai, fetchedAt: Date(), limits: [limit],
                                    status: .ok, resets: resets))
        let auth = CodexAuth(accessToken: "tok", accountID: nil, expiresAt: Date().addingTimeInterval(3600))
        let provider = OpenAIUsageProvider(authReader: StubCodexAuthReader(result: .success(auth)),
                                           httpClient: SpyHTTPClient(statusCode: 429),
                                           baseURL: URL(string: "https://chatgpt.com")!)
        let updated = await UsageRefresher.refresh(board, providers: [provider])
        XCTAssertEqual(updated.snapshot(for: .openai)?.resets, resets)
    }
}
