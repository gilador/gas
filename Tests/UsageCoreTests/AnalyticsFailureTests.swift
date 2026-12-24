import Foundation
import XCTest
@testable import UsageCore

final class AnalyticsFailureTests: XCTestCase {
    private func provider(_ id: ProviderID, client: any UsageHTTPClient) -> any UsageProvider {
        switch id {
        case .claude:
            return ClaudeUsageProvider(tokenReader: StubTokenReader(result: .success(
                ClaudeToken(accessToken: "synthetic", expiresAt: nil))), httpClient: client,
                baseURL: URL(string: "https://api.anthropic.com")!)
        case .openai:
            return OpenAIUsageProvider(authReader: StubCodexAuthReader(result: .success(
                CodexAuth(accessToken: "synthetic", accountID: "account", expiresAt: nil))), httpClient: client,
                baseURL: URL(string: "https://chatgpt.com")!)
        case .xai:
            return XAIUsageProvider(authReader: StubGrokAuthReader(result: .success(
                GrokAuth(accessToken: "synthetic", expiresAt: .distantFuture, accountFingerprint: "account"))),
                httpClient: client, versionURL: URL(fileURLWithPath: "/nonexistent/gas-test-version.json"))
        case .gemini:
            return GeminiUsageProvider(authReader: StubGeminiAuthReader(result: .success(
                GeminiAuth(accessToken: "synthetic", expiresAt: .distantFuture, accountFingerprint: "account"))),
                httpClient: client, projectID: nil)
        }
    }

    private func counted(_ id: ProviderID, client: any UsageHTTPClient) async -> [String: Int]? {
        let previous = UsageBoard()
        let updated = await UsageRefresher.refresh(previous, providers: [provider(id, client: client)])
        var counters = AnalyticsCounters()
        counters.record(updated, since: previous)
        return counters.errors[id]
    }

    func testHTTPFailuresCountByStatusCategory() async {
        for id in ProviderID.displayOrder {
            let server = await counted(id, client: SpyHTTPClient(statusCode: 503))
            XCTAssertEqual(server, ["server_error": 1], id.rawValue)
            let client = await counted(id, client: SpyHTTPClient(statusCode: 404))
            XCTAssertEqual(client, ["client_error": 1], id.rawValue)
        }
    }

    func testXAIForbiddenCountsForbidden() async {
        let errors = await counted(.xai, client: SpyHTTPClient(statusCode: 403))
        XCTAssertEqual(errors, ["forbidden": 1])
    }

    func testGeminiForbiddenCountsForbidden() async {
        let errors = await counted(.gemini, client: SpyHTTPClient(statusCode: 403))
        XCTAssertEqual(errors, ["forbidden": 1])
    }

    func testTransportFailuresCountAsNetwork() async {
        for id in ProviderID.displayOrder {
            for code in [URLError.timedOut, .notConnectedToInternet] {
                let errors = await counted(id, client: ThrowingHTTPClient(error: URLError(code)))
                XCTAssertEqual(errors, ["network": 1], "\(id.rawValue) \(code)")
            }
        }
    }

    func testUnreadableBodyCountsOther() async {
        for id in ProviderID.displayOrder {
            let errors = await counted(id, client: SpyHTTPClient(data: Data("{".utf8), statusCode: 200))
            XCTAssertEqual(errors, ["other": 1], id.rawValue)
        }
    }

    func testThrowingProviderCountsOther() async {
        let previous = UsageBoard()
        let updated = await UsageRefresher.refresh(previous, providers: [
            StubUsageProvider(id: .claude, result: .failure(StubError()))
        ])
        var counters = AnalyticsCounters()
        counters.record(updated, since: previous)
        XCTAssertEqual(counters.errors[.claude], ["other": 1])
    }

    func testFailureIsNotPersisted() async throws {
        let updated = await UsageRefresher.refresh(UsageBoard(), providers: [
            provider(.claude, client: SpyHTTPClient(statusCode: 503))
        ])
        XCTAssertEqual(updated.failure(for: .claude), .http(503))
        let decoded = try JSONDecoder().decode(UsageBoard.self, from: JSONEncoder().encode(updated))
        XCTAssertNil(decoded.failure(for: .claude))
    }

    func testSuccessClearsTheFailure() async throws {
        let failed = await UsageRefresher.refresh(UsageBoard(), providers: [
            provider(.claude, client: SpyHTTPClient(statusCode: 503))
        ])
        let fixed = await UsageRefresher.refresh(failed, providers: [
            provider(.claude, client: SpyHTTPClient(data: try Fixtures.data("usage_response")))
        ], now: Date().addingTimeInterval(3600))
        XCTAssertNil(fixed.failure(for: .claude))
    }

    func testExpiredClaudeTokenIsRecordedOnceWhenLimitsAreKept() async {
        let good = UsageSnapshot(provider: .claude, fetchedAt: Date(timeIntervalSince1970: 100),
                                 limits: [UsageLimit(id: "session", label: "Session", percentUsed: 10,
                                                     resetsAt: nil, severity: .normal)],
                                 status: .ok)
        let previous = UsageBoard(snapshots: [good])
        let expired = ClaudeUsageProvider(tokenReader: StubTokenReader(result: .success(
            ClaudeToken(accessToken: "synthetic", expiresAt: Date().addingTimeInterval(-10)))),
            httpClient: SpyHTTPClient(), baseURL: URL(string: "https://api.anthropic.com")!)
        let first = await UsageRefresher.refresh(previous, providers: [expired])
        XCTAssertEqual(first.snapshot(for: .claude)?.fetchedAt, good.fetchedAt)
        var counters = AnalyticsCounters()
        counters.record(first, since: previous)
        XCTAssertEqual(counters.signedOut, [.claude: 1])

        let second = await UsageRefresher.refresh(first, providers: [expired])
        var again = AnalyticsCounters()
        again.record(second, since: first)
        XCTAssertEqual(again, AnalyticsCounters())
    }

    func testUnchangedProviderIsNotRecordedAgain() {
        let board = UsageBoard(snapshots: [UsageSnapshot(provider: .claude, fetchedAt: Date(), limits: [],
                                                         status: .rateLimited(until: Date(), wait: 60))])
        var counters = AnalyticsCounters()
        counters.record(board, since: board)
        XCTAssertEqual(counters, AnalyticsCounters())
    }
}
