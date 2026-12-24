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
        let files = [CredentialFileSummary(client: "Claude Code", path: "~\\.claude\\.credentials.json", exists: true),
                     CredentialFileSummary(client: "Codex CLI", path: "C:\\Users\\dana\\.codex\\auth.json", exists: false)]
        let report = DiagnosticsReport.render(appVersion: "1.0.40", system: "Windows", osVersion: "10.0.26200", now: now,
                                              credentialFiles: files, board: UsageBoard(), recentLog: ["claude HTTP 200 ok"])
        XCTAssertTrue(report.contains("gas 1.0.40 · Windows 10.0.26200 · 1970-01-12T13:46:40Z"))
        XCTAssertTrue(report.contains("Claude Code · ~\\.claude\\.credentials.json · found"))
        XCTAssertTrue(report.contains("Codex CLI · custom folder · not found"))
        XCTAssertFalse(report.contains("dana"))
        XCTAssertFalse(report.contains("Keychain"))
        XCTAssertTrue(report.contains("== State"))
        XCTAssertTrue(report.contains("claude HTTP 200 ok"))
    }

    private func setupLines(lookups: [CLITool: LookupTrace], installs: [CLITool: InstallRecord],
                            home: String = "C:\\Users\\dana", windows: Bool = true) -> [String] {
        DiagnosticsReport.setupSection(tools: [.codex], lookups: lookups, installs: installs, home: home, windows: windows)
    }

    func testSetupSectionShape() {
        let steps = [
            LookupStep(source: "known", path: "C:\\Users\\dana\\AppData\\Local\\Programs\\OpenAI\\Codex\\bin\\codex.exe", check: .missing),
            LookupStep(source: "known", path: "C:\\Users\\dana\\.local\\bin\\codex.exe", check: .missing),
            LookupStep(source: "known", path: "C:\\Users\\dana\\AppData\\Roaming\\npm\\codex.cmd", check: .missing),
            LookupStep(source: "PATH", path: "D:\\tools\\codex.ps1", check: .skipped("not .exe or .cmd"))
        ]
        let record = InstallRecord(method: "irm | iex", startedAt: Date(timeIntervalSince1970: 1_000_000), seconds: 14,
                                   exitCode: 1, outcome: .failed, shellVersion: "5.1.26100.1")
        let lines = setupLines(lookups: [.codex: LookupTrace(steps: steps, used: nil)], installs: [.codex: record])
        XCTAssertEqual(lines, [
            "== Setup",
            "Codex CLI · not found",
            "  ~\\AppData\\Local\\Programs\\OpenAI\\Codex\\bin\\codex.exe · not found",
            "  ~\\.local\\bin\\codex.exe · not found",
            "  ~\\AppData\\Roaming\\npm\\codex.cmd · not found",
            "  PATH · custom folder\\codex.ps1 · skipped: not .exe or .cmd",
            "  last install · 1970-01-12T13:46:40Z · PowerShell 5.1.26100.1 irm | iex · exit 1 · 14 s · failed"
        ])
    }

    func testACancelledInstallSaysSo() {
        let record = InstallRecord(method: "curl | sh", startedAt: Date(timeIntervalSince1970: 1_000_000), seconds: 14,
                                   exitCode: nil, outcome: .cancelled, shellVersion: nil)
        XCTAssertEqual(setupLines(lookups: [:], installs: [.codex: record]).last,
                       "  last install · 1970-01-12T13:46:40Z · curl | sh · exit none · 14 s · cancelled")
    }

    func testSetupSectionFoundAndEmptyPath() {
        let found = LookupTrace(steps: [LookupStep(source: "known", path: "/Users/dana/.local/bin/codex", check: .usable)],
                                used: "/Users/dana/.local/bin/codex")
        XCTAssertEqual(setupLines(lookups: [.codex: found], installs: [:], home: "/Users/dana", windows: false),
                       ["== Setup", "Codex CLI · found at ~/.local/bin/codex", "  ~/.local/bin/codex · found"])
        let none = LookupTrace(steps: [LookupStep(source: "PATH", path: "", check: .missing)], used: nil)
        XCTAssertEqual(setupLines(lookups: [.codex: none], installs: [:]),
                       ["== Setup", "Codex CLI · not found", "  PATH · nothing found"])
    }

    func testNotCheckedYet() {
        XCTAssertEqual(setupLines(lookups: [:], installs: [:]), ["== Setup", "Codex CLI · not checked yet"])
    }

    func testInstallWithoutExitCodeOrShell() {
        let record = InstallRecord(method: "npm", startedAt: Date(timeIntervalSince1970: 1_000_000), seconds: 90,
                                   exitCode: nil, outcome: .timedOut, shellVersion: nil)
        XCTAssertEqual(setupLines(lookups: [:], installs: [.codex: record]).last,
                       "  last install · 1970-01-12T13:46:40Z · npm · exit none · 90 s · timed out")
    }

    func testUserNameNeverShows() {
        let steps = [LookupStep(source: "PATH", path: "D:\\dana-tools\\dana.cmd", check: .usable),
                     LookupStep(source: "PATH", path: "C:\\Users\\dana\\x\\codex.exe", check: .missing)]
        let lines = setupLines(lookups: [.codex: LookupTrace(steps: steps, used: "D:\\dana-tools\\dana.cmd")], installs: [:])
        let report = DiagnosticsReport.render(appVersion: "1", system: "Windows", osVersion: "10", now: now,
                                              credentialFiles: [], board: UsageBoard(snapshots: []), recentLog: [],
                                              setup: lines)
        XCTAssertFalse(report.lowercased().contains("dana"))
        XCTAssertTrue(report.contains("== Setup"))
    }

    func testMacKnownPathsShowInFull() async {
        let trace = await CLITool.codex.locateTrace(home: "/Users/dana", isExecutable: { _ in false },
                                                    shellLookup: { _ in ProcessOutput(exitCode: 1, output: "") })
        XCTAssertEqual(setupLines(lookups: [.codex: trace], installs: [:], home: "/Users/dana", windows: false), [
            "== Setup",
            "Codex CLI · not found",
            "  ~/.local/bin/codex · not found",
            "  /opt/homebrew/bin/codex · not found",
            "  /usr/local/bin/codex · not found",
            "  PATH · nothing found"
        ])
        let found = LookupTrace(steps: [LookupStep(source: "known", path: "/opt/homebrew/bin/codex", check: .usable)],
                                used: "/opt/homebrew/bin/codex")
        XCTAssertEqual(setupLines(lookups: [.codex: found], installs: [:], home: "/Users/dana", windows: false)[1],
                       "Codex CLI · found at /opt/homebrew/bin/codex")
        let onPath = LookupTrace(steps: [LookupStep(source: "PATH", path: "/opt/homebrew/bin/codex", check: .usable)],
                                 used: "/opt/homebrew/bin/codex")
        XCTAssertEqual(setupLines(lookups: [.codex: onPath], installs: [:], home: "/Users/dana", windows: false),
                       ["== Setup", "Codex CLI · found at custom folder/codex", "  PATH · custom folder/codex · found"])
    }

    func testAFailedLookupIsNotNothingFound() {
        let failed = LookupTrace(steps: [LookupStep(source: "PATH", path: "", check: .lookupFailed(2))], used: nil)
        XCTAssertEqual(setupLines(lookups: [.codex: failed], installs: [:]).last, "  PATH · lookup failed (exit 2)")
        let unfinished = LookupTrace(steps: [LookupStep(source: "PATH", path: "", check: .lookupUnfinished)], used: nil)
        XCTAssertEqual(setupLines(lookups: [.codex: unfinished], installs: [:]).last, "  PATH · lookup did not finish")
    }

    func testKeepingNameRules() {
        XCTAssertEqual(DiagnosticsPath.keepingName("D:\\tools\\codex.exe", home: "C:\\Users\\dana", windows: true), "custom folder\\codex.exe")
        XCTAssertEqual(DiagnosticsPath.keepingName("/opt/bin/codex", home: "/Users/dana", windows: false), "custom folder/codex")
        XCTAssertEqual(DiagnosticsPath.keepingName("/opt/bin/Dana", home: "/Users/dana", windows: false), "custom folder")
        XCTAssertEqual(DiagnosticsPath.keepingName("", home: "/Users/dana", windows: false), "nothing found")
        XCTAssertEqual(DiagnosticsPath.keepingName("/opt/codex", home: "", windows: false), "custom folder")
    }

    func testWindowsInstallLineNamesPowerShellOnce() {
        let record = InstallRecord(method: "irm | iex", startedAt: now, seconds: 14, exitCode: 1, outcome: .failed,
                                   shellVersion: "5.1.26100.1")
        let line = setupLines(lookups: [:], installs: [.codex: record]).last ?? ""
        XCTAssertTrue(line.contains("PowerShell 5.1.26100.1 irm | iex"))
        XCTAssertFalse(line.contains("PowerShell PowerShell"))
        XCTAssertFalse(line.contains("PowerShell 5.1.26100.1 PowerShell"))
    }

    func testPathRedactionEdgeCases() {
        let win = "C:\\Users\\dana"
        let cases: [(String, String, Bool, String)] = [
            ("C:\\Users\\dana2\\x\\codex.exe", win, true, "custom folder\\codex.exe"),
            ("\\\\?\\C:\\Users\\dana\\dana.exe", win, true, "custom folder"),
            ("C:\\Users\\dana\\x\\codex.exe", win + "\\", true, "~\\x\\codex.exe"),
            ("C:\\Users\\dana\\x\\codex.exe", win, true, "~\\x\\codex.exe"),
            (win, win, true, "custom folder"),
            ("/Users/dana/x/codex", "/Users/dana/", false, "custom folder/codex"),
            ("/Users/dana", "/Users/dana", false, "custom folder"),
            ("/Users/dana2/bin/codex", "/Users/dana", false, "custom folder/codex"),
            ("/users/DANA/x/codex", "/Users/dana", false, "custom folder/codex")
        ]
        for (path, home, windows, expected) in cases {
            let shown = DiagnosticsPath.keepingName(path, home: home, windows: windows)
            XCTAssertEqual(shown, expected)
            XCTAssertFalse(shown.lowercased().contains("dana"), "\(path) -> \(shown)")
        }
    }
}

final class DiagnosticsReportLeakTests: XCTestCase {
    private func macSetup(_ output: String) async -> [String] {
        let trace = await CLITool.codex.locateTrace(home: "/Users/dana", isExecutable: { _ in false },
                                                    shellLookup: { _ in ProcessOutput(exitCode: 0, output: output) })
        return DiagnosticsReport.setupSection(tools: [.codex], lookups: [.codex: trace], installs: [:],
                                              home: "/Users/dana", windows: false)
    }

    func testAnAliasLineNeverShows() async {
        for alias in ["alias codex='OPENAI_API_KEY=sk-FAKE-123 npx codex'",
                      "alias codex='TOKEN=sk-FAKE-123 /usr/bin/env codex'",
                      "codex: aliased to TOKEN=sk-FAKE-123 /usr/bin/env codex"] {
            let lines = await macSetup(alias + "\n")
            XCTAssertEqual(lines.last, "  PATH · a line that is not a path · skipped")
            XCTAssertFalse(lines.joined(separator: "\n").contains("FAKE"), alias)
        }
    }

    func testGeminiSetupShowsBothNamesAndTheInstallButNoOutput() async {
        let trace = await CLITool.gemini.locateTrace(home: "/Users/dana", isExecutable: { $0 == "/Users/dana/bin/gemini" }, shellLookup: { name in
            name == "agy" ? ProcessOutput(exitCode: 0, output: "alias agy='TOKEN=sk-FAKE-123 agy'\n")
                : ProcessOutput(exitCode: 0, output: "/Users/dana/bin/gemini\n")
        })
        let install = InstallRecord(method: "curl | bash", startedAt: Date(timeIntervalSince1970: 1_000_000), seconds: 14,
                                    exitCode: 0, outcome: .ok, shellVersion: nil)
        let lines = DiagnosticsReport.setupSection(tools: [.gemini], lookups: [.gemini: trace], installs: [.gemini: install],
                                                   home: "/Users/dana", windows: false)
        XCTAssertEqual(lines[1], "Gemini CLI · found at ~/bin/gemini")
        XCTAssertEqual(Array(lines.suffix(3)), [
            "  PATH agy · a line that is not a path · skipped",
            "  PATH gemini · ~/bin/gemini · found",
            "  last install · 1970-01-12T13:46:40Z · curl | bash · exit 0 · 14 s · ok"
        ])
        XCTAssertFalse(lines.joined().contains("FAKE"))
    }

    func testAWindowsLineThatIsNotAPathNeverShows() async {
        let text = "INFO: Could not find files for the given pattern(s)."
        let trace = await CLILookup.run(known: [], check: { CLITool.windowsCheck($0, fileExists: { _ in (true, false) }) },
                                        pathLookup: { .lines([text]) })
        let lines = DiagnosticsReport.setupSection(tools: [.codex], lookups: [.codex: trace], installs: [:],
                                                   home: "C:\\Users\\dana", windows: true)
        XCTAssertEqual(lines.last, "  PATH · a line that is not a path · skipped")
        XCTAssertFalse(lines.joined().contains("Could not find"))
    }

    func testAPathThatCarriesShellTextNeverShows() async {
        let lines = await macSetup("/usr/bin/env TOKEN=sk-FAKE-123 codex\n/Users/dana/bin/x TOKEN=sk-FAKE-123\n")
        XCTAssertFalse(lines.joined(separator: "\n").contains("FAKE"))
        XCTAssertEqual(Array(lines.suffix(2)), ["  PATH · custom folder · not found", "  PATH · custom folder · not found"])
    }

    func testSetupLinesAreRedacted() {
        let secret = String(repeating: "a1B2", count: 10)
        let trace = LookupTrace(steps: [LookupStep(source: "PATH", path: "/Users/dana/\(secret)/codex", check: .missing)], used: nil)
        let lines = DiagnosticsReport.setupSection(tools: [.codex], lookups: [.codex: trace], installs: [:],
                                                   home: "/Users/dana", windows: false)
        XCTAssertFalse(lines.joined().contains(secret))
        XCTAssertTrue(lines.joined().contains("[redacted]"))
    }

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

    func testReportNeverContainsTheResetAccountTag() {
        let resets = ResetSummary(available: 2, items: [], accountTag: "0123456789abcdef")
        let board = UsageBoard(snapshots: [UsageSnapshot(provider: .openai, fetchedAt: Date(), limits: [],
                                                         status: .ok, resets: resets)])
        let mac = DiagnosticsReport.render(appVersion: "1", osVersion: "1", now: Date(), keychainEntries: [],
                                           tokenStatus: "ok", board: board, recentLog: [])
        let windows = DiagnosticsReport.render(appVersion: "1", system: "Windows", osVersion: "1", now: Date(),
                                               credentialFiles: [], board: board, recentLog: [])
        for report in [mac, windows] {
            XCTAssertTrue(report.contains("\"available\" : 2"))
            XCTAssertFalse(report.contains("0123456789abcdef"))
        }
    }
}
