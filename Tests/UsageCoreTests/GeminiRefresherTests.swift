#if !os(Windows)
import XCTest
import Foundation
@testable import UsageCore

final class GeminiRefresherTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func jwt(sub: String) -> String {
        let header = Data(#"{"alg":"none"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let payload = try! JSONSerialization.data(withJSONObject: ["sub": sub]).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(header).\(payload).sig"
    }

    private func signIn(token: String, sub: String) throws {
        let expiryMs = Int64(Date().addingTimeInterval(3600).timeIntervalSince1970 * 1000)
        let url = dir.appendingPathComponent("oauth_creds.json")
        let idToken = jwt(sub: sub)
        try Data(#"{"access_token":"\#(token)","expiry_date":\#(expiryMs),"id_token":"\#(idToken)","refresh_token":"SECRET-MARKER-REFRESH"}"#.utf8)
            .write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func provider(_ client: UsageHTTPClient) -> GeminiUsageProvider {
        GeminiUsageProvider(authReader: FileGeminiAuthReader(fileURL: dir.appendingPathComponent("oauth_creds.json"),
                                                             retryDelay: 0,
                                                             keychainRunner: nil),
                            httpClient: client,
                            projectID: nil)
    }

    func testATokenRefreshDoesNotEndARateLimitWait() async throws {
        try signIn(token: "SECRET-MARKER-1", sub: "user-placeholder-1")
        let spy = SpyHTTPClient(statusCode: 429, responseHeaders: ["Retry-After": "3600"])
        let gemini = provider(spy)
        let start = Date()
        let limited = await UsageRefresher.refresh(UsageBoard(), providers: [gemini], now: start)
        guard case .rateLimited? = limited.snapshot(for: .gemini)?.status else {
            return XCTFail("expected .rateLimited")
        }

        try signIn(token: "SECRET-MARKER-2", sub: "user-placeholder-1")
        _ = await UsageRefresher.refresh(limited, providers: [gemini], now: start.addingTimeInterval(600))
        _ = await UsageRefresher.refresh(limited, providers: [gemini], now: start.addingTimeInterval(600), manual: true)
        XCTAssertEqual(spy.calls.count, 1)
    }

    func testAnotherAccountEndsARateLimitWait() async throws {
        try signIn(token: "SECRET-MARKER-1", sub: "user-placeholder-1")
        let spy = SpyHTTPClient(statusCode: 429, responseHeaders: ["Retry-After": "3600"])
        let gemini = provider(spy)
        let start = Date()
        let limited = await UsageRefresher.refresh(UsageBoard(), providers: [gemini], now: start)

        try signIn(token: "SECRET-MARKER-2", sub: "user-placeholder-2")
        _ = await UsageRefresher.refresh(limited, providers: [gemini], now: start.addingTimeInterval(600))
        XCTAssertEqual(spy.calls.count, 2)
        XCTAssertEqual(spy.calls.last?.headers["Authorization"], "Bearer SECRET-MARKER-2")
    }

    func testARejectedTokenKeepsTheLastValuesAndHoldsTheInterval() async throws {
        try signIn(token: "SECRET-MARKER-1", sub: "user-placeholder-1")
        let client = SequenceHTTPClient(statuses: [200, 401], data: try Fixtures.data("gemini_quota_response"))
        let gemini = provider(client)
        let start = Date()

        let good = await UsageRefresher.refresh(UsageBoard(), providers: [gemini], now: start)
        XCTAssertEqual(good.snapshot(for: .gemini)?.status, .ok)
        let goodLimits = good.snapshot(for: .gemini)?.limits
        XCTAssertEqual(goodLimits?.count, 3)

        let rejectedAt = start.addingTimeInterval(300)
        let rejected = await UsageRefresher.refresh(good, providers: [gemini], now: rejectedAt)
        XCTAssertEqual(rejected.snapshot(for: .gemini)?.status,
                       .stale(reason: "Open Gemini CLI to renew its sign-in", fix: .signIn))
        XCTAssertEqual(rejected.snapshot(for: .gemini)?.limits, goodLimits)
        XCTAssertEqual(rejected.snapshot(for: .gemini)?.fetchedAt, good.snapshot(for: .gemini)?.fetchedAt)
        XCTAssertEqual(rejected.lastRequest(for: .gemini), rejectedAt)

        _ = await UsageRefresher.refresh(rejected, providers: [gemini], now: rejectedAt.addingTimeInterval(120))
        _ = await UsageRefresher.refresh(rejected, providers: [gemini], now: rejectedAt.addingTimeInterval(30), manual: true)
        XCTAssertEqual(client.authorizations.count, 2)
    }

    func testAnExpiredTokenKeepsTheLastValuesWithoutARequest() async throws {
        let previous = UsageBoard(snapshots: [UsageSnapshot(
            provider: .gemini, fetchedAt: Date(timeIntervalSince1970: 100),
            limits: [UsageLimit(id: "daily_pro", label: "Pro (24h)", percentUsed: 30, resetsAt: nil, severity: .normal)],
            status: .ok)])
        let spy = SpyHTTPClient()
        let expired = GeminiUsageProvider(
            authReader: StubGeminiAuthReader(result: .success(GeminiAuth(accessToken: "SECRET-MARKER-1",
                                                                         expiresAt: Date().addingTimeInterval(-60),
                                                                         accountFingerprint: "acct"))),
            httpClient: spy,
            projectID: nil)
        let board = await UsageRefresher.refresh(previous, providers: [expired])
        XCTAssertEqual(board.snapshot(for: .gemini)?.status,
                       .stale(reason: "Open Gemini CLI to renew its sign-in", fix: .signIn))
        XCTAssertEqual(board.snapshot(for: .gemini)?.limits.map(\.percentUsed), [30])
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testGeminiIsNeverSampledFast() async throws {
        try signIn(token: "SECRET-MARKER-1", sub: "user-placeholder-1")
        let client = SequenceHTTPClient(statuses: [200, 200], data: try Fixtures.data("gemini_quota_response"))
        let gemini = provider(client)
        XCTAssertNil(gemini.fastMinimumInterval)
        let start = Date()
        let first = await UsageRefresher.refresh(UsageBoard(), providers: [gemini], now: start, urgent: [.gemini])
        _ = await UsageRefresher.refresh(first, providers: [gemini], now: start.addingTimeInterval(115), urgent: [.gemini])
        XCTAssertEqual(client.authorizations.count, 1)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
        func increment() { lock.lock(); value += 1; lock.unlock() }
    }

    private func deniedByTheKeychain(_ probes: Counter) -> GeminiUsageProvider {
        let reader = FileGeminiAuthReader(fileURL: dir.appendingPathComponent("missing.json"),
                                          retryDelay: 0,
                                          keychainRunner: { _, _ in
            probes.increment()
            return (128, Data())
        })
        return GeminiUsageProvider(authReader: reader, httpClient: SpyHTTPClient(), projectID: nil)
    }

    func testKeychainDenialIsRememberedAcrossAutoRefreshesAndRetriedOnManualRefresh() async {
        let probes = Counter()
        let gemini = deniedByTheKeychain(probes)
        let start = Date()

        let first = await UsageRefresher.refresh(UsageBoard(), providers: [gemini], now: start)
        XCTAssertEqual(first.snapshot(for: .gemini)?.status, .keychainDenied)
        XCTAssertEqual(probes.count, 1)

        let second = await UsageRefresher.refresh(first, providers: [gemini], now: start.addingTimeInterval(300))
        XCTAssertEqual(second.snapshot(for: .gemini)?.status, .keychainDenied)
        XCTAssertEqual(probes.count, 1)

        let manual = await UsageRefresher.refresh(second, providers: [gemini], now: start.addingTimeInterval(600), manual: true)
        XCTAssertEqual(manual.snapshot(for: .gemini)?.status, .keychainDenied)
        XCTAssertEqual(probes.count, 2)
    }

    func testAManualRefreshInsideTheSharedWaitDoesNotBringTheKeychainPromptBack() async {
        for asking: Set<ProviderID> in [[], [.xai]] {
            let probes = Counter()
            let gemini = deniedByTheKeychain(probes)
            let others = [ProviderID.claude, .xai].map {
                CountingUsageProvider(id: $0, result: .success(UsageSnapshot(provider: $0, fetchedAt: Date(), limits: [], status: .ok)),
                                      minimumInterval: 270)
            }
            let providers: [any UsageProvider] = [others[0], others[1], gemini]
            let start = Date()
            let first = await UsageRefresher.refresh(UsageBoard(), providers: [others[0], gemini], now: start)
            XCTAssertEqual(probes.count, 1)

            let held = await UsageRefresher.refresh(first, providers: providers, now: start.addingTimeInterval(20),
                                                    manual: true, asking: asking)
            _ = await UsageRefresher.refresh(held, providers: providers, now: start.addingTimeInterval(300))
            XCTAssertEqual(probes.count, 1)
        }
    }

    func testActingOnADeniedProviderInsideTheSharedWaitAsksTheKeychainAgain() async {
        let probes = Counter()
        let gemini = deniedByTheKeychain(probes)
        var board = UsageBoard()
        let start = Date()
        board.markRequested(.claude, at: start)
        let claude = CountingUsageProvider(id: .claude, result: .failure(URLError(.unknown)))
        let first = await UsageRefresher.refresh(board, providers: [gemini], now: start)
        _ = await UsageRefresher.refresh(first, providers: [claude, gemini], now: start.addingTimeInterval(20),
                                         manual: true, asking: [.gemini])
        XCTAssertEqual(probes.count, 2)
        XCTAssertEqual(claude.calls, 0)
    }
}
#endif
