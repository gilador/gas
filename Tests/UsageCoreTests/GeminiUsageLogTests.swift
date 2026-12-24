import XCTest
import Foundation
@testable import UsageCore

final class GeminiUsageLogTests: XCTestCase {
    private let markers = ["SECRET-MARKER-1", "SECRET-MARKER-2", "SECRET-MARKER-3", "SECRET-MARKER-4",
                           "SECRET-MARKER-5", "SECRET-MARKER-6", "SECRET-MARKER-7"]

    private var hostileBody: Data {
        Data(#"{"error":{"status":"SECRET-MARKER-2","message":"token SECRET-MARKER-3 rejected","code":401,"details":[{"reason":"SECRET-MARKER-4"}]},"note":"SECRET-MARKER-5"}"#.utf8)
    }

    private var hostileHeaders: [String: String] {
        ["Retry-After": "SECRET-MARKER-6", "WWW-Authenticate": "Bearer error=\"SECRET-MARKER-7\"",
         "X-Echo": "Bearer SECRET-MARKER-1"]
    }

    func testNothingTheServerSendsReachesTheLogOrDiagnostics() async throws {
        var board = UsageBoard()
        for status in [200, 400, 401, 403, 429, 500] {
            let gemini = GeminiUsageProvider(
                authReader: StubGeminiAuthReader(result: .success(GeminiAuth(accessToken: "SECRET-MARKER-1",
                                                                             expiresAt: Date().addingTimeInterval(3600),
                                                                             accountFingerprint: "acct"))),
                httpClient: SpyHTTPClient(data: hostileBody, statusCode: status, responseHeaders: hostileHeaders),
                projectID: nil)
            let snapshot = try await gemini.fetch().snapshot
            board.replace(snapshot)
            XCTAssertTrue(UsageLog.recentLines().last?.contains("gemini HTTP \(status) ") == true, "\(status)")
        }
        let log = UsageLog.recentLines().joined(separator: "\n")
        let report = DiagnosticsReport.render(appVersion: "1", osVersion: "1", now: Date(), keychainEntries: [],
                                              tokenStatus: "ok · no expiry", board: board,
                                              recentLog: UsageLog.recentLines())
        for marker in markers {
            XCTAssertFalse(log.contains(marker), "log leaked \(marker)")
            XCTAssertFalse(report.contains(marker), "report leaked \(marker)")
        }
    }

    func testNetworkErrorLogsOnlyTheCode() async throws {
        let gemini = GeminiUsageProvider(
            authReader: StubGeminiAuthReader(result: .success(GeminiAuth(accessToken: "SECRET-MARKER-1",
                                                                         expiresAt: Date().addingTimeInterval(3600),
                                                                         accountFingerprint: "acct"))),
            httpClient: ThrowingHTTPClient(error: URLError(.timedOut, userInfo: [NSLocalizedDescriptionKey: "SECRET-MARKER-2"])),
            projectID: nil)
        _ = try await gemini.fetch()
        XCTAssertEqual(UsageLog.recentLines().last?.hasSuffix(" gemini network error \(URLError.timedOut.rawValue)"), true)
        XCTAssertFalse(UsageLog.recentLines().joined().contains("SECRET-MARKER"))
    }

    func testAntigravityPathLeaksNothingToLogOrDiagnostics() async throws {
        var board = UsageBoard()
        for status in [200, 401, 403, 429, 500] {
            let gemini = GeminiUsageProvider(
                authReader: StubGeminiAuthReader(result: .success(GeminiAuth(accessToken: "SECRET-MARKER-1",
                                                                             expiresAt: Date().addingTimeInterval(3600),
                                                                             accountFingerprint: "acct",
                                                                             source: .antigravity))),
                httpClient: SpyHTTPClient(data: hostileBody, statusCode: status, responseHeaders: hostileHeaders),
                projectID: "proj-1")
            board.replace(try await gemini.fetch().snapshot)
        }
        let log = UsageLog.recentLines().joined(separator: "\n")
        let report = DiagnosticsReport.render(appVersion: "1", osVersion: "1", now: Date(), keychainEntries: [],
                                              tokenStatus: "ok · no expiry", board: board,
                                              recentLog: UsageLog.recentLines())
        for marker in markers {
            XCTAssertFalse(log.contains(marker), "log leaked \(marker)")
            XCTAssertFalse(report.contains(marker), "report leaked \(marker)")
        }
    }
}
