import XCTest
@testable import UsageCore
@testable import UsageEngine

/// ADR 0004 and ADR 0011: no token, account id or server text may reach a message for the UI.
final class EngineLeakTests: XCTestCase {
    private let tokenMarker = "sk-ant-oat01-LEAKTOKEN0123456789abcdefghijklmnop"
    private let jwtMarker = "eyJhbGciOiJMEAKJWT01.eyJzdWIiOiJMEAKJWT02.c2lnbmF0dXJlLEAKJWT03"
    private let accountMarker = "acct-LEAKACCOUNT-0123456789abcdefghijklmnopq"
    private let serverMarker = "LEAKSERVERTEXT"
    private let bearerMarker = "Bearer LEAKBEARER"

    private var markers: [String] {
        [tokenMarker, jwtMarker, accountMarker, serverMarker, "LEAKTOKEN", "LEAKJWT", "LEAKACCOUNT", "LEAKBEARER"]
    }

    func testNoMarkerReachesStateNotifyOrDiagnostics() async throws {
        let clock = TestClock()
        let reset = clock.now.addingTimeInterval(3600)
        var round = 0
        let claude = ScriptedProvider(.claude) { [self] _ in
            round += 1
            switch round {
            case 1:
                return FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: clock.now, limits: [
                    UsageLimit(id: "weekly_scoped#\(self.tokenMarker)", label: "Weekly (\(self.tokenMarker))", percentUsed: 97,
                               resetsAt: reset, severity: .critical),
                    UsageLimit(id: self.jwtMarker, label: "\(self.bearerMarker) \(self.jwtMarker)", percentUsed: 99,
                               resetsAt: reset, severity: .critical)
                ], status: .ok), requestSent: true, credentialFingerprint: self.accountMarker)
            default:
                return FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: clock.now, limits: [],
                                                            status: .error(message: "\(self.serverMarker) \(self.tokenMarker)")),
                                    requestSent: true, credentialFingerprint: self.accountMarker, failure: .http(500))
            }
        }
        let openai = ScriptedProvider(.openai) { [self] _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .openai, fetchedAt: clock.now, limits: [],
                                                 status: .stale(reason: "\(self.serverMarker): \(self.accountMarker)", fix: .signIn)),
                         requestSent: true, credentialFingerprint: self.accountMarker)
        }
        let harness = EngineHarness(providers: [claude, openai], clock: clock)
        await harness.start()
        await harness.send(.copyDiagnostics)
        await harness.advance(300)
        await harness.send(.copyDiagnostics)
        openai.answer { [self] _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .openai, fetchedAt: clock.now, limits: [],
                                                 status: .rateLimited(until: clock.now.addingTimeInterval(600), wait: 600)),
                         requestSent: true, credentialFingerprint: self.accountMarker)
        }
        await harness.advance(300)
        await harness.send(.copyDiagnostics)

        let lines = harness.sink.lines
        XCTAssertTrue(lines.contains { $0.contains(#""type":"notify""#) })
        XCTAssertTrue(lines.contains { $0.contains(#""type":"diagnostics""#) })
        XCTAssertTrue(lines.contains { $0.contains(#""type":"state""#) })
        for line in lines {
            for marker in markers {
                XCTAssertFalse(line.contains(marker), "\(marker) leaked into \(line.prefix(60))")
            }
        }
        XCTAssertTrue(lines.contains { $0.contains("Couldn't read usage data") })
    }

    func testSetupRowsCarryOnlyGasText() async {
        let clock = TestClock()
        let claude = ScriptedProvider(.claude) { [self] _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: clock.now, limits: [],
                                                 status: .error(message: "\(self.serverMarker) \(self.tokenMarker)")),
                         requestSent: true, credentialFingerprint: self.accountMarker)
        }
        let openai = ScriptedProvider(.openai) { [self] _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .openai, fetchedAt: clock.now, limits: [],
                                                 status: .stale(reason: "\(self.serverMarker) \(self.jwtMarker)", fix: .signIn)),
                         requestSent: true)
        }
        let backend = StubSetupBackend(installed: [.claude],
                                       installOutput: ProcessOutput(exitCode: 1, output: "\(serverMarker) \(tokenMarker) C:\\Users\\LEAKHOME"))
        let harness = EngineHarness(providers: [claude, openai], clock: clock, setupBackend: backend)
        await harness.start()
        await harness.send(.setup(provider: .openai, action: .setUp))
        await harness.send(.signIn(provider: .claude))
        await harness.send(.setup(provider: .claude, action: .tryAgain))
        await harness.send(.copyDiagnostics)

        let lines = harness.sink.lines
        XCTAssertTrue(lines.contains { $0.contains("Install failed: the installer stopped with an error") })
        XCTAssertTrue(lines.contains { $0.contains("Can't read usage: Couldn't read usage data") })
        for line in lines {
            for marker in markers + ["LEAKHOME", "claude.exe", "codex.exe"] {
                XCTAssertFalse(line.contains(marker), "\(marker) leaked into \(line.prefix(60))")
            }
        }
    }

    func testNothingFromGeminiReachesTheUIOrDiagnosticsOnWindows() async {
        let clock = TestClock()
        var round = 0
        let gemini = ScriptedProvider(.gemini, manualMinimumInterval: 0) { [self] _ in
            round += 1
            let status: FetchStatus = round == 1 ? .ok : .error(message: "\(self.serverMarker) \(self.bearerMarker)")
            return FetchOutcome(snapshot: UsageSnapshot(provider: .gemini, fetchedAt: clock.now, limits: [
                UsageLimit(id: "weekly_scoped#\(self.tokenMarker)", label: "Weekly \(self.jwtMarker)", percentUsed: 40,
                           resetsAt: clock.now.addingTimeInterval(86_400), severity: .normal)
            ], status: status), requestSent: true, credentialFingerprint: self.accountMarker)
        }
        let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
        let backend = StubSetupBackend(installed: [.gemini],
                                       installOutput: ProcessOutput(exitCode: 1, output: "\(serverMarker) C:\\Users\\LEAKHOME"))
        let harness = EngineHarness(providers: [claude, gemini], clock: clock, platform: .windows, setupBackend: backend) {
            $0.set(SettingKey.providerEnabled(.gemini), .bool(true))
        }
        await harness.start()
        await harness.advance(60)
        await harness.send(.refresh)
        await harness.send(.setup(provider: .gemini, action: .tryAgain))
        await harness.send(.signIn(provider: .gemini))
        await harness.send(.copyDiagnostics)

        let lines = harness.sink.lines
        XCTAssertTrue(lines.contains { $0.contains(#""id":"gemini""#) })
        XCTAssertTrue(lines.contains { $0.contains("Couldn't read usage data") })
        for line in lines {
            for marker in markers + ["LEAKHOME", "gemini.exe"] {
                XCTAssertFalse(line.contains(marker), "\(marker) leaked into \(line.prefix(60))")
            }
        }
    }

    func testNothingFromGrokReachesTheUIOrDiagnosticsOnWindows() async {
        let clock = TestClock()
        var round = 0
        let xai = ScriptedProvider(.xai, manualMinimumInterval: 0) { [self] _ in
            round += 1
            let status: FetchStatus = round == 1 ? .ok : .stale(reason: "\(self.serverMarker) \(self.jwtMarker)", fix: .signIn)
            return FetchOutcome(snapshot: UsageSnapshot(provider: .xai, fetchedAt: clock.now, limits: [
                UsageLimit(id: "monthly", label: "Monthly \(self.bearerMarker) \(self.tokenMarker)", percentUsed: 40,
                           resetsAt: clock.now.addingTimeInterval(86_400), severity: .normal)
            ], status: status), requestSent: true, credentialFingerprint: self.accountMarker)
        }
        let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
        let backend = StubSetupBackend(installed: [.grok],
                                       installOutput: ProcessOutput(exitCode: 1, output: "\(serverMarker) C:\\Users\\LEAKHOME"))
        let harness = EngineHarness(providers: [claude, xai], clock: clock, platform: .windows, setupBackend: backend) {
            $0.set(SettingKey.providerEnabled(.xai), .bool(true))
        }
        await harness.start()
        await harness.advance(60)
        await harness.send(.refresh)
        await harness.send(.setup(provider: .xai, action: .tryAgain))
        await harness.send(.signIn(provider: .xai))
        await harness.send(.copyDiagnostics)

        let lines = harness.sink.lines
        XCTAssertTrue(lines.contains { $0.contains(#""id":"xai""#) })
        XCTAssertTrue(lines.contains { $0.contains("Couldn't read usage data") })
        for line in lines {
            for marker in markers + ["LEAKHOME", "grok.exe"] {
                XCTAssertFalse(line.contains(marker), "\(marker) leaked into \(line.prefix(60))")
            }
        }
    }

    func testNothingFromGitHubOrTheSystemReachesTheUIFromAnUpdate() async {
        struct Leaky: LocalizedError {
            let text: String
            var errorDescription: String? { text }
        }
        let clock = TestClock()
        let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
        let source = StubReleaseSource(.failure(Leaky(text: "\(serverMarker) \(tokenMarker)")))
        let network = UpdateNetwork()
        let release = windowsRelease("1.3.0")
        network.answer(release.checksumURL, .failure(Leaky(text: "\(serverMarker) \(bearerMarker)")))
        let recorder = InstallerRecorder()
        let harness = EngineHarness(providers: [claude], clock: clock,
                                    updates: UpdateServices(source: source, fetch: network.fetch, launch: recorder.launch))
        await harness.start()
        await harness.send(.update(.check))
        source.answer(.success(release))
        await harness.send(.update(.check))
        await harness.send(.update(.install))
        network.answer(release.checksumURL, .success(Data("\(serverMarker) \(jwtMarker)".utf8)))
        await harness.send(.update(.install))
        await harness.send(.copyDiagnostics)

        let lines = harness.sink.lines
        XCTAssertTrue(lines.contains { $0.contains("Couldn't check: GitHub could not be reached") })
        XCTAssertTrue(lines.contains { $0.contains("Update failed: the download did not finish") })
        XCTAssertTrue(lines.contains { $0.contains("Update failed: the release has no checksum") })
        XCTAssertTrue(lines.contains { $0.contains("update check failed: other") })
        for line in lines {
            for marker in markers {
                XCTAssertFalse(line.contains(marker), "\(marker) leaked into \(line.prefix(60))")
            }
        }
    }

    func testSanitizerKeepsResets() {
        let resets = ResetSummary(available: 2, items: [ResetItem(kind: nil, expiresAt: Date())], accountTag: nil)
        let snapshot = UsageSnapshot(provider: .openai, fetchedAt: Date(), limits: [], status: .ok, resets: resets)
        XCTAssertEqual(Sanitizer.snapshot(snapshot).resets, resets)
    }

    func testSanitizerDropsTheAccountTagAndUnknownKinds() {
        let expiry = Date(timeIntervalSince1970: 1000)
        let resets = ResetSummary(available: 2, items: [ResetItem(kind: serverMarker, expiresAt: expiry)],
                                  accountTag: "0123456789abcdef")
        let snapshot = UsageSnapshot(provider: .openai, fetchedAt: Date(), limits: [], status: .ok, resets: resets)
        XCTAssertEqual(Sanitizer.snapshot(snapshot).resets,
                       ResetSummary(available: 2, items: [ResetItem(kind: nil, expiresAt: expiry)], accountTag: nil))
    }

    func testTheSanitizerKeepsGasTextAndDropsTheRest() {
        XCTAssertEqual(Sanitizer.message("Unauthorized — open Codex to refresh"), "Unauthorized — open Codex to refresh")
        XCTAssertEqual(Sanitizer.message("Couldn't renew — sign in to Codex"), "Couldn't renew — sign in to Codex")
        XCTAssertEqual(Sanitizer.message("HTTP 503"), "HTTP 503")
        XCTAssertEqual(Sanitizer.message("HTTP 503 \(serverMarker)"), "Couldn't read usage data")
        XCTAssertEqual(Sanitizer.label("Weekly (Opus)"), "Weekly (Opus)")
        XCTAssertFalse(Sanitizer.label("Weekly (\(tokenMarker))").contains("LEAKTOKEN"))
        XCTAssertLessThanOrEqual(Sanitizer.label(String(repeating: "a b ", count: 40)).count, Sanitizer.maximumLabelLength)
    }
}
