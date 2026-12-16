import XCTest
@testable import UsageCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class DiagnosticsReportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testTokenStatusShowsTheExpiryOnly() {
        let token = ClaudeToken(accessToken: "sk-secret", expiresAt: now.addingTimeInterval(3600))
        XCTAssertEqual(DiagnosticsReport.tokenStatus(.success(token), now: now), "ok · expires 1970-01-12T14:46:40Z")
    }

    func testTokenStatusMarksAnExpiredToken() {
        let token = ClaudeToken(accessToken: "sk-secret", expiresAt: now.addingTimeInterval(-60))
        XCTAssertEqual(DiagnosticsReport.tokenStatus(.success(token), now: now), "expired · 1970-01-12T13:45:40Z")
    }

    func testTokenStatusWithoutExpiry() {
        let token = ClaudeToken(accessToken: "sk-secret", expiresAt: nil)
        XCTAssertEqual(DiagnosticsReport.tokenStatus(.success(token), now: now), "ok · no expiry")
    }

    func testTokenStatusForReadFailures() {
        XCTAssertEqual(DiagnosticsReport.tokenStatus(.failure(TokenReaderError.notFound), now: now), "not found")
        XCTAssertEqual(DiagnosticsReport.tokenStatus(.failure(TokenReaderError.accessDenied), now: now), "access denied")
    }

    func testReportListsEverySection() {
        let entries = [KeychainEntrySummary(service: "Claude Code-credentials-2f838907", account: "dana", modified: now)]
        let board = UsageBoard(snapshots: [UsageSnapshot(provider: .claude, fetchedAt: now, limits: [],
                                                         status: .rateLimited(until: now, wait: 1555))])
        let report = DiagnosticsReport.render(appVersion: "1.0.13 (17)", osVersion: "Version 26.0", now: now,
                                              keychainEntries: entries, tokenStatus: "ok · no expiry",
                                              board: board, recentLog: ["claude HTTP 429 retry-after=1555"])
        XCTAssertTrue(report.contains("gas 1.0.13 (17) · macOS Version 26.0 · 1970-01-12T13:46:40Z"))
        XCTAssertTrue(report.contains("Claude Code-credentials-2f838907 · account dana · modified 1970-01-12T13:46:40Z"))
        XCTAssertTrue(report.contains("gas reads: Claude Code-credentials · ok · no expiry"))
        XCTAssertTrue(report.contains("\"rateLimited\""))
        XCTAssertTrue(report.contains("claude HTTP 429 retry-after=1555"))
    }

    func testReportSaysWhenNoEntryExists() {
        let report = DiagnosticsReport.render(appVersion: "1", osVersion: "1", now: now, keychainEntries: [],
                                              tokenStatus: "not found", board: UsageBoard(), recentLog: [])
        XCTAssertTrue(report.contains("no Claude Code entries"))
        XCTAssertTrue(report.contains("no requests since launch"))
    }

    func testFileReportNamesTheSystemAndSaysWhichCredentialFilesExist() {
        let files = [CredentialFileSummary(client: "Claude Code", path: "C:\\Users\\dana\\.claude\\.credentials.json", exists: true),
                     CredentialFileSummary(client: "Codex CLI", path: "C:\\Users\\dana\\.codex\\auth.json", exists: false)]
        let report = DiagnosticsReport.render(appVersion: "1.0.40", system: "Windows", osVersion: "10.0.26200", now: now,
                                              credentialFiles: files, board: UsageBoard(), recentLog: ["claude HTTP 200 ok"])
        XCTAssertTrue(report.contains("gas 1.0.40 · Windows 10.0.26200 · 1970-01-12T13:46:40Z"))
        XCTAssertTrue(report.contains("Claude Code · C:\\Users\\dana\\.claude\\.credentials.json · found"))
        XCTAssertTrue(report.contains("Codex CLI · C:\\Users\\dana\\.codex\\auth.json · not found"))
        XCTAssertFalse(report.contains("Keychain"))
        XCTAssertTrue(report.contains("== State"))
        XCTAssertTrue(report.contains("claude HTTP 200 ok"))
    }
}

final class DiagnosticsReportLeakTests: XCTestCase {
    func testReportCarriesNoServerTextOrSecrets() {
        let marker = "sk-test-SECRET-MARKER-0123456789abcdef"
        let url = URL(string: "https://api.example.com/usage")!
        let response = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil,
                                       headerFields: ["Retry-After": marker])!
        UsageLog.response(.openai, response,
                          data: Data(#"{"error":{"type":"DIAGTYPE","message":"DIAGMSG \#(marker)","code":"DIAGCODE"}}"#.utf8))
        UsageLog.note("diag Bearer DIAGBEARER")
        let report = DiagnosticsReport.render(appVersion: "1", osVersion: "1", now: Date(), keychainEntries: [],
                                              tokenStatus: "ok · no expiry", board: UsageBoard(),
                                              recentLog: UsageLog.recentLines())
        for leaked in [marker, "DIAGTYPE", "DIAGMSG", "DIAGCODE", "DIAGBEARER"] {
            XCTAssertFalse(report.contains(leaked), leaked)
        }
        XCTAssertTrue(report.contains("openai HTTP 401 unauthorized retry-after=- bytes="))
    }
}
