import XCTest
@testable import UsageCore
@testable import UsageEngine

final class PlatformTests: XCTestCase {
    func testGrokAndGeminiAreOfferedOnWindowsAndStayOffUntilTurnedOn() {
        XCTAssertEqual(EnginePlatform.windows.providers, [.claude, .openai, .xai, .gemini])
        XCTAssertEqual(EnginePlatform.macos.providers, [.claude, .openai, .xai, .gemini])
        let all: [any UsageProvider] = ProviderID.displayOrder.map { id in
            ScriptedProvider(id) { _ in okOutcome(id, at: Date(), []) }
        }
        XCTAssertEqual(ProviderFactory.available(all, platform: .windows).map(\.id), [.claude, .openai, .xai, .gemini])
        XCTAssertEqual(DemoProvider.all(platform: .windows).map(\.id), [.claude, .openai, .xai, .gemini])
        let settings = SettingsStore(fileURL: temporaryDirectory().appendingPathComponent("settings.json"),
                                     providers: EnginePlatform.windows.providers)
        XCTAssertEqual(settings.value("providerEnabled.xai"), .bool(false))
        XCTAssertEqual(settings.value("providerEnabled.gemini"), .bool(false))
        XCTAssertEqual(settings.enabledProviders, [.claude, .openai])
    }

    func testTheRunningSystemOffersGrokAndGemini() {
        let live = ProviderFactory.live(environment: [:])
        XCTAssertTrue(live.contains { $0.id == .xai })
        XCTAssertTrue(live.contains { $0.id == .gemini })
        #if os(Windows)
        XCTAssertEqual(EnginePlatform.current, .windows)
        #endif
    }

    func testTheGrokSignInFileIsListedForDiagnostics() throws {
        #if !os(Windows)
        throw XCTSkip("Windows paths go through URL, which only keeps them on Windows")
        #endif
        let files = ProviderFactory.credentialFiles(environment: [:], platform: .windows)
        XCTAssertEqual(files.map(\.client), ["Claude Code", "Codex CLI", "Grok CLI", "Antigravity (agy)", "Gemini CLI"])
        XCTAssertTrue(files[2].path.hasSuffix("auth.json"))
        XCTAssertEqual(files[3].path, #"~\.gemini\antigravity-cli\antigravity-oauth-token"#)
        XCTAssertEqual(files[4].path, #"~\.gemini\oauth_creds.json"#)
    }

    func testTheGeminiSignInFilesAreListedForDiagnosticsByLocationOnly() {
        let home = "/Users/ava"
        let files = ProviderFactory.credentialFiles(environment: ["GEMINI_CLI_HOME": home], platform: .macos, home: home)
        XCTAssertEqual(files.suffix(2).map(\.client), ["Antigravity (agy)", "Gemini CLI"])
        XCTAssertEqual(files.suffix(2).map(\.path), ["~/.gemini/antigravity-cli/antigravity-oauth-token", "~/.gemini/oauth_creds.json"])
    }

    func testWindowsDiagnosticsShowASignInFolderInHomeRelativeToHomeWhateverItsSpelling() throws {
        #if !os(Windows)
        throw XCTSkip("Windows paths go through URL, which only keeps them on Windows")
        #endif
        let environment = ["CLAUDE_CONFIG_DIR": #"c:\users\ava\.claude"#,
                           "CODEX_HOME": #"C:/Users/AVA/.codex/"#,
                           "GROK_HOME": #"C:\Users\Ava\\.grok\"#,
                           "GEMINI_CLI_HOME": #"c:/users/AVA/"#]
        let files = ProviderFactory.credentialFiles(environment: environment, platform: .windows, home: #"C:\Users\Ava"#)
        XCTAssertEqual(files.map(\.path), [#"~\.claude\.credentials.json"#, #"~\.codex\auth.json"#, #"~\.grok\auth.json"#,
                                           #"~\.gemini\antigravity-cli\antigravity-oauth-token"#, #"~\.gemini\oauth_creds.json"#])
        let slashedHome = ProviderFactory.credentialFiles(environment: ["CLAUDE_CONFIG_DIR": #"C:\Users\Ava\.claude"#],
                                                          platform: .windows, home: "/C:/Users/Ava/")
        XCTAssertEqual(slashedHome[0].path, #"~\.claude\.credentials.json"#)
    }

    func testWindowsDiagnosticsShowNoPathForASignInFolderOutsideHome() {
        let home = #"C:\Users\Ava"#
        let outside = [#"D:\Ava\claude"#, #"\\server\Ava\codex"#, #"C:\Users\Ava\..\Bob\.grok"#, #"C:\Users\Ava2\.claude"#,
                       #"\\?\C:\Users\Ava\.claude"#, #"C:\Users\Ava\Ava-notes\.claude"#, "relative\\Ava", ""]
        for folder in outside {
            let environment = ["CLAUDE_CONFIG_DIR": folder, "CODEX_HOME": folder, "GROK_HOME": folder]
            for file in ProviderFactory.credentialFiles(environment: environment, platform: .windows, home: home) {
                XCTAssertEqual(file.path, DiagnosticsPath.customFolder, folder)
            }
        }
        XCTAssertEqual(DiagnosticsPath.windows(#"C:\Users\Ava\.claude\.credentials.json"#, home: ""), DiagnosticsPath.customFolder)
    }

    func testTheWindowsReportNeverCarriesTheUserNameOrAFullPath() async throws {
        #if !os(Windows)
        throw XCTSkip("Windows paths go through URL, which only keeps them on Windows")
        #endif
        let marker = "ZqMarkerUser"
        let home = #"C:\Users\"# + marker
        let environment = ["USERPROFILE": home, "HOMEDRIVE": "C:", "HOMEPATH": #"\Users\"# + marker,
                           "LOCALAPPDATA": home + #"\AppData\Local"#, "APPDATA": home + #"\AppData\Roaming"#,
                           "TEMP": home + #"\AppData\Local\Temp"#, "USERNAME": marker,
                           "GAS_STATE_DIR": home + #"\gas-state"#, "GROK_BIN_DIR": home + #"\bin"#,
                           "CLAUDE_CONFIG_DIR": #"c:\USERS\"# + marker.lowercased() + #"\.claude"#,
                           "CODEX_HOME": #"D:\"# + marker + #"\codex"#,
                           "GROK_HOME": #"\\server\"# + marker + #"\grok"#]
        UsageLog.note("engine could not save settings, will try again")
        let files = ProviderFactory.credentialFiles(environment: environment, platform: .windows, home: home)
        let report = DiagnosticsReport.render(appVersion: "1.0.40", system: "Windows", osVersion: "10.0.26200", now: Date(),
                                              credentialFiles: files, board: UsageBoard(), recentLog: UsageLog.recentLines())
        XCTAssertFalse(report.lowercased().contains(marker.lowercased()), report)
        XCTAssertFalse(report.contains(":\\"), report)
        XCTAssertFalse(report.contains("\\\\"), report)
        XCTAssertTrue(report.contains(#"Claude Code · ~\.claude\.credentials.json · "#), report)
        XCTAssertTrue(report.contains("Codex CLI · \(DiagnosticsPath.customFolder) · "), report)
        XCTAssertTrue(report.contains("Grok CLI · \(DiagnosticsPath.customFolder) · "), report)

        #if os(Windows)
        let realHome = FileManager.default.homeDirectoryForCurrentUser.path
        let state = temporaryDirectory().appendingPathComponent(marker, isDirectory: true)
        var live = environment
        live["CLAUDE_CONFIG_DIR"] = realHome.uppercased() + #"\.claude"#
        let engine = EngineBootstrap.make(options: EngineOptions(stateDirectory: state, appVersion: "1", demo: false),
                                          environment: live, sink: RecordingSink(), platform: .windows)
        let text = await engine.diagnosticsReport()
        XCTAssertFalse(text.lowercased().contains(marker.lowercased()), text)
        XCTAssertFalse(text.contains(":\\") || text.contains(":/"), text)
        XCTAssertTrue(text.contains(#"Claude Code · ~\.claude\.credentials.json · "#), text)
        #endif
    }

    func testGrokIsReadOnlyAfterItIsTurnedOnInSettings() async {
        let clock = TestClock()
        let xai = ScriptedProvider(.xai) { _ in okOutcome(.xai, at: clock.now, [makeLimit("monthly", "Monthly (Grok CLI)", 50)]) }
        let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
        let harness = EngineHarness(providers: [claude, xai], clock: clock, platform: .windows)
        await harness.start()
        XCTAssertEqual(xai.fetches, 0)
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude"])
        XCTAssertEqual(harness.sink.lastState?.settings["providerEnabled.xai"], .bool(false))
        let available = harness.sink.lastState?.availableProviders ?? []
        XCTAssertEqual(available.map(\.id), ["claude", "openai", "xai", "gemini"])
        XCTAssertEqual(available.map(\.name), ["Claude", "OpenAI", "xAI (Grok)", "Gemini"])
        XCTAssertEqual(available.map(\.enabled), [true, false, false, false])
        XCTAssertEqual(available[2].helpText,
                       #"Reads the Grok CLI's sign-in from %USERPROFILE%\.grok\auth.json to show your Grok usage."#)
        XCTAssertNil(available[0].helpText)
        await harness.send(.setProviderEnabled(provider: .xai, enabled: true))
        XCTAssertEqual(xai.fetches, 1)
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude", "xai"])
        XCTAssertTrue(harness.sink.lastState?.tray.tooltip.contains("xAI: 50% left") ?? false)
    }

    func testGeminiIsReadOnlyAfterItIsTurnedOnInSettings() async {
        let clock = TestClock()
        let gemini = ScriptedProvider(.gemini) { _ in okOutcome(.gemini, at: clock.now, [makeLimit("session", "Session (5h)", 30)]) }
        let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
        let harness = EngineHarness(providers: [claude, gemini], clock: clock, platform: .windows)
        await harness.start()
        XCTAssertEqual(gemini.fetches, 0)
        XCTAssertEqual(harness.sink.lastState?.settings["providerEnabled.gemini"], .bool(false))
        let available = harness.sink.lastState?.availableProviders ?? []
        XCTAssertEqual(available.last?.helpText,
                       #"Reads the Antigravity (agy) or Gemini CLI sign-in from %USERPROFILE%\.gemini to show your Gemini usage."#)
        await harness.send(MessageCodec.decodeInbound(#"{"type":"setProviderEnabled","provider":"gemini","enabled":true}"#)!)
        XCTAssertEqual(gemini.fetches, 1)
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude", "gemini"])
        XCTAssertTrue(harness.sink.lastState?.tray.tooltip.contains("Gemini: 70% left") ?? false)
        await harness.send(MessageCodec.decodeInbound(#"{"type":"setProviderEnabled","provider":"gemini","enabled":false}"#)!)
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude"])
    }

    func testGeminiStatusTextsReachTheUI() {
        for text in ["Open agy to renew its sign-in", "Open Gemini CLI to renew its sign-in", "Gemini requires Google sign-in",
                     "Can't read Gemini sign-in", "Gemini denied access", "Gemini returned no usage"] {
            XCTAssertEqual(Sanitizer.message(text), text)
        }
        XCTAssertEqual(StateBuilder.signInHint(.gemini, platform: .windows), "Run agy login (or gemini) in PowerShell")
    }

    func testTheGrokHelpTextNamesThePathOfEachSystem() {
        XCTAssertEqual(StateBuilder.providerHelp(.xai, platform: .macos),
                       "Reads the Grok CLI's sign-in from ~/.grok/auth.json to show your Grok usage.")
        XCTAssertEqual(StateBuilder.providerHelp(.gemini, platform: .macos),
                       "Reads the Antigravity (agy) or Gemini CLI sign-in from ~/.gemini to show your Gemini usage.")
        XCTAssertNil(StateBuilder.providerHelp(.openai, platform: .windows))
    }

    func testSignInHintsOnWindowsNameAConsoleNotTheMacTerminal() {
        for provider in ProviderID.displayOrder {
            XCTAssertFalse(StateBuilder.signInHint(provider, platform: .windows).contains("Terminal"), "\(provider)")
        }
        XCTAssertEqual(StateBuilder.signInHint(.xai, platform: .windows), "Run grok login in PowerShell")
        XCTAssertEqual(StateBuilder.signInHint(.xai, platform: .macos), ProviderID.xai.signInHint)
    }

    func testOptionsComeFromArgumentsThenEnvironment() {
        let parsed = EngineOptions.parse(arguments: ["--state-dir", "C:/gas-build/state", "--app-version", "1.0.40"],
                                         environment: ["GAS_STATE_DIR": "C:/elsewhere", "GAS_DEBUG_DEMO": "1"])
        XCTAssertEqual(parsed.stateDirectory.lastPathComponent, "state")
        XCTAssertEqual(parsed.appVersion, "1.0.40")
        XCTAssertTrue(parsed.demo)
        let fromEnvironment = EngineOptions.parse(arguments: [], environment: ["GAS_STATE_DIR": "C:/elsewhere"])
        XCTAssertEqual(fromEnvironment.stateDirectory.lastPathComponent, "elsewhere")
        XCTAssertEqual(fromEnvironment.appVersion, "dev")
        XCTAssertFalse(fromEnvironment.demo)
        let windows = EngineOptions.parse(arguments: [], environment: ["LOCALAPPDATA": "C:/Users/dana/AppData/Local"],
                                          platform: .windows)
        XCTAssertEqual(windows.stateDirectory.lastPathComponent, "gas")
        XCTAssertEqual(windows.stateDirectory.deletingLastPathComponent().lastPathComponent, "Local")
    }

    func testDemoProvidersReturnTheCannedNumbersWithoutTheNetwork() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let demo = DemoProvider.all(platform: .windows, clock: { now })
        let claude = try await demo[0].fetch()
        let openai = try await demo[1].fetch()
        XCTAssertFalse(claude.requestSent)
        XCTAssertEqual(claude.snapshot.limits.map(\.percentUsed), [72, 41])
        XCTAssertEqual(openai.snapshot.limits.map(\.percentUsed), [91, 88])
        XCTAssertEqual(openai.snapshot.limits.map(\.severity), [.critical, .critical])
        XCTAssertEqual(claude.snapshot.limits.map(\.severity), [.warning, .normal])
    }

    func testBootstrapInDemoModeWritesOnlyItsSettingsFolder() async {
        let folder = temporaryDirectory()
        let sink = RecordingSink()
        let engine = EngineBootstrap.make(options: EngineOptions(stateDirectory: folder, appVersion: "1", demo: true),
                                          environment: [:], sink: sink, platform: .windows)
        await engine.start()
        await engine.waitForIdle()
        XCTAssertEqual(sink.lastState?.providers.map(\.id), ["claude", "openai", "xai", "gemini"])
        XCTAssertEqual(sink.lastState?.tray.text, "9")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("usage_board.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("alert_state.json").path))
    }

    func testAReleaseBuildAlwaysUsesTheProductionEndpoints() {
        let environment = ["ANTHROPIC_BASE_URL": "https://gateway.example.com", "CHATGPT_BASE_URL": "http://localhost:4000"]
        XCTAssertEqual(ServiceEndpoints.resolve(environment: environment, isDebug: false), .production)
        XCTAssertEqual(ServiceEndpoints.resolve(environment: [:], isDebug: false), .production)
        XCTAssertEqual(ServiceEndpoints.production.claude.absoluteString, "https://api.anthropic.com")
        XCTAssertEqual(ServiceEndpoints.production.openAI.absoluteString, "https://chatgpt.com")
    }

    func testADebugBuildTakesOnlyHTTPSOrLoopbackOverrides() {
        let accepted = ["https://gateway.example.com", "HTTPS://Gateway.Example.com:8443/base", "http://127.0.0.1:4000",
                        "http://localhost:4000", "http://LOCALHOST"]
        for value in accepted {
            let endpoints = ServiceEndpoints.resolve(environment: ["ANTHROPIC_BASE_URL": value, "CHATGPT_BASE_URL": value], isDebug: true)
            XCTAssertEqual(endpoints.claude.absoluteString, value, value)
            XCTAssertEqual(endpoints.openAI.absoluteString, value, value)
        }
        let rejected = ["", " ", "http://gateway.example.com", "http://192.168.1.5:4000", "http://[::2]:4000",
                        "http://localhost.example.com", "http://127.0.0.1@evil.example", "https://user:pass@gateway.example.com",
                        "ftp://localhost", "file:///C:/x", "javascript:alert(1)", "localhost:4000", "api.anthropic.com",
                        "https://", "https:///path", "not a url", "://localhost"]
        for value in rejected {
            let endpoints = ServiceEndpoints.resolve(environment: ["ANTHROPIC_BASE_URL": value, "CHATGPT_BASE_URL": value], isDebug: true)
            XCTAssertEqual(endpoints, .production, value)
        }
        XCTAssertEqual(ServiceEndpoints.resolve(environment: [:], isDebug: true), .production)
    }

    func testDemoModeKeepsEveryFileInADemoFolder() async throws {
        let folder = temporaryDirectory()
        let real = folder.appendingPathComponent("settings.json")
        let original = Data(#"{"providerEnabled.openai":true}"#.utf8)
        try original.write(to: real)
        let sink = RecordingSink()
        let engine = EngineBootstrap.make(options: EngineOptions(stateDirectory: folder, appVersion: "1", demo: true),
                                          environment: [:], sink: sink, platform: .windows)
        await engine.start()
        _ = await engine.handle(line: #"{"type":"setProviderEnabled","provider":"openai","enabled":false}"#)
        await engine.waitForIdle()
        XCTAssertEqual(try Data(contentsOf: real), original)
        let demoSettings = folder.appendingPathComponent("demo", isDirectory: true).appendingPathComponent("settings.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: demoSettings.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names, ["demo", "settings.json"])
    }
}
