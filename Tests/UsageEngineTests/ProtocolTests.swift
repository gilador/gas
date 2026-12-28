import XCTest
@testable import UsageCore
@testable import UsageEngine

final class InboundDecodingTests: XCTestCase {
    func testEveryCommandDecodes() {
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"refresh"}"#), .refresh)
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"copyDiagnostics"}"#), .copyDiagnostics)
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"menuOpened"}"#), .menuOpened)
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"quit"}"#), .quit)
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"setSetting","key":"warningThreshold","value":70}"#),
                       .setSetting(key: "warningThreshold", value: .number(70)))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"setSetting","key":"desktopPanelOriginX","value":null}"#),
                       .setSetting(key: "desktopPanelOriginX", value: .null))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"setProviderEnabled","provider":"openai","enabled":false}"#),
                       .setProviderEnabled(provider: .openai, enabled: false))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"networkChanged","connected":true}"#),
                       .networkChanged(connected: true))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"setProviderEnabled","provider":"gemini","enabled":true}"#),
                       .setProviderEnabled(provider: .gemini, enabled: true))
    }

    func testUnknownOrMalformedLinesDecodeToNothing() {
        for line in ["", "garbage", "[]", "42", #"{"type":"launchMissiles"}"#, #"{"kind":"refresh"}"#,
                     #"{"type":"setSetting","key":"warningThreshold"}"#,
                     #"{"type":"setProviderEnabled","provider":"copilot","enabled":true}"#,
                     #"{"type":"setProviderEnabled","provider":"claude","enabled":"yes"}"#,
                     #"{"type":"networkChanged"}"#, #"{"type":"refresh""#] {
            XCTAssertNil(MessageCodec.decodeInbound(line), line)
        }
    }

    func testExtraFieldsAreIgnored() {
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"refresh","from":"tray"}"#), .refresh)
    }

    func testEncodedCommandsDecodeBack() {
        let all: [InboundMessage] = [.refresh, .copyDiagnostics, .menuOpened, .quit,
                                     .setSetting(key: "usageDisplay", value: .string("used")),
                                     .setProviderEnabled(provider: .claude, enabled: true),
                                     .networkChanged(connected: false),
                                     .useReset(provider: .openai, confirmed: true, offer: ProtocolFixtures.resetOffer), .resetsSeen(provider: .openai)]
        for message in all {
            XCTAssertEqual(MessageCodec.decodeInbound(MessageCodec.encodeInbound(message)), message)
        }
    }
}

final class OutboundEncodingTests: XCTestCase {
    func testEveryMessageIsOneLineAndDecodesBack() throws {
        let messages: [OutboundMessage] = [.hello(ProtocolFixtures.hello), .notify(ProtocolFixtures.notify),
                                           .diagnostics(ProtocolFixtures.diagnostics),
                                           .state(ProtocolFixtures.healthyState), .state(ProtocolFixtures.problemState),
                                           .state(ProtocolFixtures.setupState), .state(ProtocolFixtures.setupBusyState),
                                           .state(ProtocolFixtures.updateFailedState),
                                           .state(ProtocolFixtures.resetsState), .state(ProtocolFixtures.resetsFailedState),
                                           .notify(ProtocolFixtures.resetNotify)]
        for message in messages {
            let line = try MessageCodec.line(message)
            XCTAssertFalse(line.contains("\n"))
            XCTAssertEqual(try MessageCodec.decodeOutbound(Data(line.utf8)), message)
            let object = try JSONDecoder().decode(JSONValue.self, from: Data(line.utf8))
            XCTAssertEqual(object["type"], .string(message.type))
        }
    }

    func testHelloCarriesTheProtocolVersion() throws {
        let line = try MessageCodec.line(.hello(HelloMessage(engineVersion: "1.0.40", platform: "windows")))
        let object = try JSONDecoder().decode(JSONValue.self, from: Data(line.utf8))
        XCTAssertEqual(object["protocol"], .number(1))
        XCTAssertEqual(object["engineVersion"], .string("1.0.40"))
    }

    func testDatesAreISO8601() throws {
        let line = try MessageCodec.line(.state(ProtocolFixtures.healthyState))
        XCTAssertTrue(line.contains(#""generatedAt":"2026-12-16T12:00:00Z""#))
    }
}

final class ProtocolFixtureTests: XCTestCase {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures", isDirectory: true).appendingPathComponent("protocol", isDirectory: true)
    private var updating: Bool { ProcessInfo.processInfo.environment["GAS_UPDATE_FIXTURES"] != nil }

    private func check(_ message: OutboundMessage, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let url = Self.folder.appendingPathComponent(name)
        let encoded = try MessageCodec.data(message, pretty: true)
        if updating {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try (encoded + Data("\n".utf8)).write(to: url)
        }
        let fixture = try Data(contentsOf: url)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: fixture),
                       try JSONDecoder().decode(JSONValue.self, from: encoded),
                       "\(name) is out of date; run the tests with GAS_UPDATE_FIXTURES=1", file: file, line: line)
        XCTAssertEqual(try MessageCodec.decodeOutbound(fixture), message, file: file, line: line)
    }

    func testHelloFixture() throws { try check(.hello(ProtocolFixtures.hello), "hello.json") }
    func testNotifyFixture() throws { try check(.notify(ProtocolFixtures.notify), "notify.json") }
    func testDiagnosticsFixture() throws { try check(.diagnostics(ProtocolFixtures.diagnostics), "diagnostics.json") }
    func testHealthyStateFixture() throws { try check(.state(ProtocolFixtures.healthyState), "state-healthy.json") }
    func testProblemStateFixture() throws { try check(.state(ProtocolFixtures.problemState), "state-problems.json") }
    func testSetupStateFixture() throws { try check(.state(ProtocolFixtures.setupState), "state-setup.json") }
    func testSetupBusyStateFixture() throws { try check(.state(ProtocolFixtures.setupBusyState), "state-setup-busy.json") }
    func testGrokStateFixture() throws { try check(.state(ProtocolFixtures.grokState), "state-grok.json") }
    func testGeminiStateFixtures() throws {
        try check(.state(ProtocolFixtures.geminiState), "state-gemini.json")
    }
    func testChristmasStateFixture() throws { try check(.state(ProtocolFixtures.christmasState), "state-christmas.json") }
    func testResetFixtures() throws {
        try check(.state(ProtocolFixtures.resetsState), "state-resets.json")
        try check(.state(ProtocolFixtures.resetsFailedState), "state-resets-failed.json")
        try check(.notify(ProtocolFixtures.resetNotify), "notify-reset.json")
    }
    func testUpdateFixtures() throws {
        try check(.state(ProtocolFixtures.updateAvailableState), "state-update-available.json")
        try check(.state(ProtocolFixtures.updateDownloadingState), "state-update-downloading.json")
        try check(.state(ProtocolFixtures.updateInstallingState), "state-update-installing.json")
        try check(.state(ProtocolFixtures.updateFailedState), "state-update-failed.json")
        try check(.state(ProtocolFixtures.updateCheckFailedState), "state-update-check-failed.json")
    }

    func testTheUpdateFixturesShowEachPhase() {
        XCTAssertEqual(ProtocolFixtures.healthyState.update.phase, .idle)
        XCTAssertEqual(ProtocolFixtures.healthyState.update.statusText, "Version 1.0.40")
        XCTAssertEqual(ProtocolFixtures.grokState.tray.dot, false)
        let available = ProtocolFixtures.updateAvailableState
        XCTAssertEqual(available.update.phase, .available)
        XCTAssertEqual(available.update.banner?.buttons.map(\.id), ["later", "install"])
        XCTAssertEqual(available.tray.dot, true)
        XCTAssertEqual(available.whatsNew.unseen, false)
        XCTAssertEqual(ProtocolFixtures.updateInstallingState.update.banner?.busy, true)
        XCTAssertEqual(ProtocolFixtures.updateFailedState.update.banner?.buttons.map(\.id), ["openReleasePage", "install"])
        XCTAssertEqual(ProtocolFixtures.updateCheckFailedState.update.dot, false)
        XCTAssertNil(ProtocolFixtures.updateCheckFailedState.update.banner)
    }

    func testInboundFixturesDecode() throws {
        let expected: [String: InboundMessage] = [
            "refresh.json": .refresh,
            "setSetting.json": .setSetting(key: "warningThreshold", value: .number(70)),
            "setProviderEnabled.json": .setProviderEnabled(provider: .openai, enabled: false),
            "copyDiagnostics.json": .copyDiagnostics,
            "menuOpened.json": .menuOpened,
            "networkChanged.json": .networkChanged(connected: true),
            "quit.json": .quit,
            "setup.json": .setup(provider: .claude, action: .setUp),
            "setup-cancel.json": .setup(provider: nil, action: .cancel),
            "setupInspect.json": .setupInspect,
            "signIn.json": .signIn(provider: .openai),
            "setSetting-setupShown.json": .setSetting(key: "setupShown", value: .bool(true)),
            "whatsNewSeen.json": .whatsNewSeen,
            "update-check.json": .update(.check),
            "update-install.json": .update(.install),
            "update-later.json": .update(.later),
            "useReset.json": .useReset(provider: .openai, confirmed: true, offer: ProtocolFixtures.resetOffer),
            "resetsSeen.json": .resetsSeen(provider: .openai)
        ]
        let inbound = Self.folder.appendingPathComponent("inbound", isDirectory: true)
        for (name, message) in expected.sorted(by: { $0.key < $1.key }) {
            let url = inbound.appendingPathComponent(name)
            if updating {
                try FileManager.default.createDirectory(at: inbound, withIntermediateDirectories: true)
                let value = try JSONDecoder().decode(JSONValue.self, from: Data(MessageCodec.encodeInbound(message).utf8))
                try (MessageCodec.encoder(pretty: true).encode(value) + Data("\n".utf8)).write(to: url)
            }
            let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            XCTAssertEqual(MessageCodec.decodeInbound(text), message, name)
        }
    }

    func testProblemStateShowsEachProblem() {
        let state = ProtocolFixtures.problemState
        XCTAssertEqual(state.providers.map(\.status.kind), [.needsSignIn, .ok, .rateLimited])
        XCTAssertTrue(state.providers[1].lowFuel)
        XCTAssertTrue(state.tray.lowFuel)
        XCTAssertEqual(state.providers[0].status.message, "Not logged in. Run /login in Claude Code.")
    }

    func testTheMinimizedPanelShowsTheTimeLeftWhileLowOnFuel() {
        let panels = ProtocolFixtures.problemState.providers.map(\.panel)
        XCTAssertEqual(panels.map(\.minimizedText), ["—", "10m", "64%"])
        XCTAssertEqual(panels.map(\.minimizedLowFuel), [false, true, false])
        let healthy = ProtocolFixtures.healthyState.providers
        XCTAssertEqual(healthy.map(\.panel.minimizedText), healthy.map(\.panel.percentText))
        XCTAssertEqual(healthy.map(\.panel.minimizedLowFuel), [false, false])
    }

    func testSetupStatesShowEachKindOfRow() {
        XCTAssertEqual(ProtocolFixtures.setupState.setup?.rows.map(\.kind), ["installFailed", "notLoggedIn", "cliMissing", "cliMissing"])
        XCTAssertEqual(ProtocolFixtures.setupState.firstRun, FirstRunState(ready: true, openSetup: true))
        XCTAssertEqual(ProtocolFixtures.setupBusyState.setup?.rows.map(\.kind), ["ready", "installing", "turnedOff", "turnedOff"])
        XCTAssertNil(ProtocolFixtures.setupBusyState.firstRun)
        XCTAssertNil(ProtocolFixtures.healthyState.setup)
    }

    func testWhatsNewIsUnseenOnlyWhereTheFixtureSaysSo() {
        XCTAssertEqual(ProtocolFixtures.healthyState.whatsNew.unseen, true)
        XCTAssertEqual(ProtocolFixtures.healthyState.tray.dot, true)
        XCTAssertEqual(ProtocolFixtures.healthyState.whatsNew.items.map(\.icon), ["fixes", "login", "login", "update"])
        XCTAssertEqual(ProtocolFixtures.healthyState.whatsNew.history.map(\.version), ["1.0.45", "1.0.43", "1.0.42", "1.0.40"])
        XCTAssertEqual(ProtocolFixtures.healthyState.whatsNew.revision, 8)
        XCTAssertEqual(ProtocolFixtures.setupState.whatsNew.unseen, false)
        XCTAssertEqual(ProtocolFixtures.setupBusyState.whatsNew.unseen, false)
        XCTAssertEqual(ProtocolFixtures.grokState.whatsNew.unseen, false)
        XCTAssertEqual(ProtocolFixtures.grokState.tray.dot, false)
    }

    func testOnlyTheChristmasFixtureHasASeason() {
        let christmas = ProtocolFixtures.christmasState
        XCTAssertEqual(christmas.panel.seasonalTheme, .christmas)
        XCTAssertEqual(christmas.whatsNew.items.map(\.icon), ["holiday-christmas", "fixes", "login", "login", "update"])
        XCTAssertEqual(christmas.whatsNew.unseen, true)
        for state in [ProtocolFixtures.healthyState, ProtocolFixtures.problemState, ProtocolFixtures.grokState] {
            XCTAssertNil(state.panel.seasonalTheme)
        }
    }

    func testTheGeminiStateOnWindowsOffersSetUpLikeGrok() {
        let state = ProtocolFixtures.geminiState
        XCTAssertEqual(state.providers.map(\.id), ["claude", "gemini"])
        XCTAssertEqual(state.availableProviders.map(\.id), ["claude", "openai", "xai", "gemini"])
        XCTAssertEqual(state.availableProviders.map(\.enabled), [true, true, false, true])
        XCTAssertEqual(state.setup?.rows.map(\.provider), ["claude", "openai", "xai", "gemini"])
        XCTAssertEqual(state.setup?.rows.map(\.needsAttention), [false, false, false, true])
        XCTAssertEqual(state.setup?.rows[3].buttons.map(\.id), ["setUp", "dontUse"])
        XCTAssertNil(state.setup?.rows[3].installPageUrl)
    }

    func testTheGrokStateOnWindowsHasThreeProvidersAndAnXAISetupRow() {
        let state = ProtocolFixtures.grokState
        XCTAssertEqual(state.providers.map(\.id), ["claude", "openai", "xai"])
        XCTAssertEqual(state.availableProviders.map(\.enabled), [true, true, true, false])
        XCTAssertEqual(state.setup?.rows.map(\.kind), ["ready", "ready", "cliMissing", "cliMissing"])
        XCTAssertEqual(state.setup?.rows[2].buttons.map(\.id), ["setUp", "dontUse"])
        XCTAssertEqual(state.tray.tooltip, "gas\nClaude: 59% left\nOpenAI: 46% left\nxAI: 77% left")
    }
}

/// Fixed inputs for the golden files that the Windows UI's tests read too.
enum ProtocolFixtures {
    static let now = ISO8601DateFormatter().date(from: "2026-12-16T12:00:00Z")!

    static let hello = HelloMessage(engineVersion: "1.0.40", platform: "windows")

    static let notify = NotificationTexts.messages(for: [
        ThresholdCrossing(provider: .openai, limit: makeLimit("session", "Session (5h)", 91), level: .critical, threshold: 85)
    ])[0]

    static let diagnostics = DiagnosticsMessage(text: DiagnosticsReport.render(
        appVersion: "1.0.40", system: "Windows", osVersion: "10.0.26200", now: now,
        credentialFiles: [CredentialFileSummary(client: "Claude Code", path: "~/.claude/.credentials.json", exists: false),
                          CredentialFileSummary(client: "Codex CLI", path: "~/.codex/auth.json", exists: true)],
        board: UsageBoard(), recentLog: ["2026-12-16T11:55:00Z openai HTTP 200 ok retry-after=- bytes=512"]))

    static func settings(_ platform: EnginePlatform, _ values: [String: JSONValue] = [:],
                         whatsNewSeen: Int? = nil) -> SettingsStore {
        var store = SettingsStore(fileURL: temporaryDirectory("fixture").appendingPathComponent("settings.json"),
                                  providers: platform.providers)
        for (key, value) in values { store.set(key, value) }
        if let whatsNewSeen { store.markWhatsNewSeen(whatsNewSeen) }
        return store
    }

    static var healthyState: StateMessage {
        let claude = UsageSnapshot(provider: .claude, fetchedAt: now.addingTimeInterval(-120), limits: [
            makeLimit("session", "Session (5h)", 28, resetsAt: now.addingTimeInterval(3 * 3600 + 12 * 60)),
            makeLimit("weekly_all", "Weekly", 41, resetsAt: now.addingTimeInterval(5 * 86_400 + 21 * 3600)),
            makeLimit("weekly_scoped#Opus", "Weekly (Opus)", 12, resetsAt: now.addingTimeInterval(5 * 86_400 + 21 * 3600))
        ], status: .ok)
        let openAIReset = now.addingTimeInterval(4 * 3600)
        let openAI = UsageSnapshot(provider: .openai, fetchedAt: now, limits: [
            makeLimit("session", "Session (5h)", 54, resetsAt: openAIReset),
            makeLimit("weekly_all", "Weekly", 30, resetsAt: now.addingTimeInterval(3 * 86_400))
        ], status: .ok)
        var history = UsageHistory()
        history.record(UsageSnapshot(provider: .openai, fetchedAt: now.addingTimeInterval(-600),
                                     limits: [makeLimit("session", "Session (5h)", 50, resetsAt: openAIReset)], status: .ok),
                       now: now.addingTimeInterval(-600))
        history.record(openAI, now: now)
        var board = UsageBoard(snapshots: [claude, openAI])
        board.markRequested(.claude, at: now.addingTimeInterval(-120))
        board.markRequested(.openai, at: now)
        return StateBuilder.build(StateInput(
            now: now, board: board, history: history, settings: settings(.windows),
            nextRefresh: [.claude: now.addingTimeInterval(180), .openai: now.addingTimeInterval(300)],
            manualDebounceEnd: now.addingTimeInterval(60), calendar: utcCalendar, platform: .windows, update: idleUpdate))
    }

    static var setupState: StateMessage {
        let claude = UsageSnapshot(provider: .claude, fetchedAt: now, limits: [], status: .needsSignIn)
        let openAI = UsageSnapshot(provider: .openai, fetchedAt: now, limits: [], status: .needsSignIn)
        return StateBuilder.build(StateInput(
            now: now, board: UsageBoard(snapshots: [claude, openAI]), history: UsageHistory(), settings: settings(.windows),
            nextRefresh: [.claude: now.addingTimeInterval(300), .openai: now.addingTimeInterval(300)],
            calendar: utcCalendar, platform: .windows, whatsNew: WhatsNewInput(freshInstall: true),
            setup: SetupInput(rows: [.claude: .installFailed(InstallText.failed), .openai: .notLoggedIn, .xai: .cliMissing, .gemini: .cliMissing],
                              canInstall: [.claude, .openai, .xai, .gemini],
                              installPages: [.claude: CLITool.claude.windowsInstallPageForFixtures,
                                             .openai: CLITool.codex.windowsInstallPageForFixtures,
                                             .xai: URL(string: "https://x.ai/cli")!,
                                             .gemini: URL(string: "https://antigravity.google/download")!],
                              openRequest: 1, firstRunReady: true),
            update: idleUpdate))
    }

    static var setupBusyState: StateMessage {
        let claude = UsageSnapshot(provider: .claude, fetchedAt: now, limits: [makeLimit("session", "Session (5h)", 28)], status: .ok)
        return StateBuilder.build(StateInput(
            now: now, board: UsageBoard(snapshots: [claude]), history: UsageHistory(),
            settings: settings(.windows, [SettingKey.setupShown: .bool(true)], whatsNewSeen: WhatsNewNotes.revision),
            nextRefresh: [.claude: now.addingTimeInterval(300), .openai: now.addingTimeInterval(300)],
            inFlight: true, calendar: utcCalendar, platform: .windows,
            setup: SetupInput(rows: [.claude: .ready, .openai: .installing, .xai: .turnedOff, .gemini: .turnedOff],
                              canInstall: [.claude, .openai, .xai, .gemini],
                              installPages: [.claude: CLITool.claude.windowsInstallPageForFixtures,
                                             .openai: CLITool.codex.windowsInstallPageForFixtures,
                                             .xai: URL(string: "https://x.ai/cli")!,
                                             .gemini: URL(string: "https://antigravity.google/download")!]),
            update: idleUpdate))
    }

    static var grokState: StateMessage {
        let claude = UsageSnapshot(provider: .claude, fetchedAt: now.addingTimeInterval(-120), limits: [
            makeLimit("session", "Session (5h)", 28, resetsAt: now.addingTimeInterval(3 * 3600)),
            makeLimit("weekly_all", "Weekly", 41, resetsAt: now.addingTimeInterval(5 * 86_400))
        ], status: .ok)
        let openAI = UsageSnapshot(provider: .openai, fetchedAt: now, limits: [
            makeLimit("session", "Session (5h)", 54, resetsAt: now.addingTimeInterval(4 * 3600)),
            makeLimit("weekly_all", "Weekly", 30, resetsAt: now.addingTimeInterval(3 * 86_400))
        ], status: .ok)
        let xai = UsageSnapshot(provider: .xai, fetchedAt: now.addingTimeInterval(-60), limits: [
            makeLimit("monthly", "Monthly (Grok CLI)", 23, resetsAt: now.addingTimeInterval(12 * 86_400))
        ], status: .ok)
        return StateBuilder.build(StateInput(
            now: now, board: UsageBoard(snapshots: [claude, openAI, xai]), history: UsageHistory(),
            settings: settings(.windows, [SettingKey.setupShown: .bool(true), SettingKey.providerEnabled(.xai): .bool(true)],
                               whatsNewSeen: WhatsNewNotes.revision),
            nextRefresh: [.claude: now.addingTimeInterval(180), .openai: now.addingTimeInterval(300),
                          .xai: now.addingTimeInterval(240)],
            calendar: utcCalendar, platform: .windows,
            setup: SetupInput(rows: [.claude: .ready, .openai: .ready, .xai: .cliMissing, .gemini: .cliMissing], canInstall: [.claude, .openai, .xai, .gemini],
                              installPages: [.claude: CLITool.claude.windowsInstallPageForFixtures,
                                             .openai: CLITool.codex.windowsInstallPageForFixtures,
                                             .xai: URL(string: "https://x.ai/cli")!,
                                             .gemini: URL(string: "https://antigravity.google/download")!]),
            update: idleUpdate))
    }

    static var geminiState: StateMessage {
        let claude = UsageSnapshot(provider: .claude, fetchedAt: now.addingTimeInterval(-120), limits: [
            makeLimit("session", "Session (5h)", 28, resetsAt: now.addingTimeInterval(3 * 3600)),
            makeLimit("weekly_all", "Weekly", 41, resetsAt: now.addingTimeInterval(5 * 86_400))
        ], status: .ok)
        let gemini = UsageSnapshot(provider: .gemini, fetchedAt: now.addingTimeInterval(-60), limits: [
            makeLimit("session", "Session (5h)", 12, resetsAt: now.addingTimeInterval(2 * 3600)),
            makeLimit("weekly_all", "Weekly", 35, resetsAt: now.addingTimeInterval(4 * 86_400))
        ], status: .ok)
        return StateBuilder.build(StateInput(
            now: now, board: UsageBoard(snapshots: [claude, gemini]), history: UsageHistory(),
            settings: settings(.windows, [SettingKey.setupShown: .bool(true), SettingKey.providerEnabled(.gemini): .bool(true)],
                               whatsNewSeen: WhatsNewNotes.revision),
            nextRefresh: [.claude: now.addingTimeInterval(180), .gemini: now.addingTimeInterval(240)],
            calendar: utcCalendar, platform: .windows,
            setup: SetupInput(rows: [.claude: .ready, .openai: .ready, .xai: .cliMissing, .gemini: .cliMissing],
                              canInstall: [.claude, .openai, .xai, .gemini],
                              installPages: [.claude: CLITool.claude.windowsInstallPageForFixtures,
                                             .openai: CLITool.codex.windowsInstallPageForFixtures,
                                             .xai: URL(string: "https://x.ai/cli")!,
                                             .gemini: URL(string: "https://antigravity.google/download")!]),
            update: idleUpdate))
    }

    static var problemState: StateMessage {
        let openAIReset = now.addingTimeInterval(2 * 3600)
        let openAI = UsageSnapshot(provider: .openai, fetchedAt: now, limits: [
            makeLimit("session", "Session (5h)", 90, resetsAt: openAIReset),
            makeLimit("weekly_all", "Weekly", 70, resetsAt: now.addingTimeInterval(6 * 86_400))
        ], status: .ok)
        var history = UsageHistory()
        history.record(UsageSnapshot(provider: .openai, fetchedAt: now.addingTimeInterval(-600),
                                     limits: [makeLimit("session", "Session (5h)", 80, resetsAt: openAIReset)], status: .ok),
                       now: now.addingTimeInterval(-600))
        history.record(openAI, now: now)
        let claude = UsageSnapshot(provider: .claude, fetchedAt: now.addingTimeInterval(-30), limits: [], status: .needsSignIn)
        let xai = UsageSnapshot(provider: .xai, fetchedAt: now.addingTimeInterval(-3600), limits: [
            makeLimit("monthly", "Monthly (Grok CLI)", 64, resetsAt: now.addingTimeInterval(9 * 86_400))
        ], status: .rateLimited(until: now.addingTimeInterval(25 * 60), wait: 30 * 60))
        let board = UsageBoard(snapshots: [claude, openAI, xai])
        return StateBuilder.build(StateInput(
            now: now, board: board, history: history,
            settings: settings(.macos, [SettingKey.usageDisplay: .string("used"),
                                        SettingKey.showResetCountdown: .bool(false),
                                        SettingKey.providerEnabled(.xai): .bool(true),
                                        SettingKey.panelOriginX: .number(1200),
                                        SettingKey.panelOriginY: .number(40)]),
            nextRefresh: [.claude: now.addingTimeInterval(270), .openai: now.addingTimeInterval(110),
                          .xai: now.addingTimeInterval(25 * 60)],
            inFlight: true,
            alerts: [.openai: ActiveAlert(start: now, critical: true, lowFuel: true)],
            alertsEndAt: now.addingTimeInterval(AlertBlink.duration),
            calendar: utcCalendar, platform: .macos, update: idleUpdate))
    }

    static var christmasState: StateMessage {
        let christmasEve = ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z")!
        let claude = UsageSnapshot(provider: .claude, fetchedAt: christmasEve.addingTimeInterval(-120), limits: [
            makeLimit("session", "Session (5h)", 28, resetsAt: christmasEve.addingTimeInterval(3 * 3600)),
            makeLimit("weekly_all", "Weekly", 41, resetsAt: christmasEve.addingTimeInterval(5 * 86_400))
        ], status: .ok)
        return StateBuilder.build(StateInput(
            now: christmasEve, board: UsageBoard(snapshots: [claude]), history: UsageHistory(),
            settings: settings(.windows, [SettingKey.setupShown: .bool(true)], whatsNewSeen: 3),
            nextRefresh: [.claude: christmasEve.addingTimeInterval(180)],
            calendar: utcCalendar, platform: .windows, update: idleUpdate))
    }

    static let resetNotify = NotificationTexts.message(for: ResetText.notice(
        ResetArrival(provider: .openai, kind: nil, expiresAt: now.addingTimeInterval(10 * 86_400)), calendar: utcCalendar))

    static let resetOffer = "5B0C6C5E-6F0B-4B59-9E43-0C1B7C1F2D3A"

    static var resetsState: StateMessage {
        resetsState(ResetState(countText: ResetCountText.text(for: 1),
                               countHelp: ResetText.badgeHelp(available: 1, clickable: true),
                               rowText: ResetText.row(available: 1, firstExpiry: now.addingTimeInterval(10 * 86_400), isNew: true,
                                                      calendar: utcCalendar),
                               glows: true, button: .ready))
    }

    static var resetsFailedState: StateMessage {
        resetsState(ResetState(countText: ResetCountText.text(for: 2),
                               countHelp: ResetText.badgeHelp(available: 2),
                               rowText: ResetText.row(available: 2, firstExpiry: nil, isNew: false, calendar: utcCalendar),
                               button: .checking, result: ResetText.result(.failed, for: .openai)))
    }

    private static func resetsState(_ resets: ResetState) -> StateMessage {
        let claude = UsageSnapshot(provider: .claude, fetchedAt: now, limits: [
            makeLimit("session", "Session (5h)", 28, resetsAt: now.addingTimeInterval(3 * 3600))
        ], status: .ok)
        let openAI = UsageSnapshot(provider: .openai, fetchedAt: now, limits: [
            makeLimit("session", "Session (5h)", 54, resetsAt: now.addingTimeInterval(4 * 3600)),
            makeLimit("weekly_all", "Weekly", 30, resetsAt: now.addingTimeInterval(3 * 86_400))
        ], status: .ok)
        return StateBuilder.build(StateInput(
            now: now, board: UsageBoard(snapshots: [claude, openAI]), history: UsageHistory(),
            settings: settings(.windows, [SettingKey.setupShown: .bool(true)], whatsNewSeen: WhatsNewNotes.revision),
            nextRefresh: [.claude: now.addingTimeInterval(300), .openai: now.addingTimeInterval(300)],
            calendar: utcCalendar, platform: .windows, update: idleUpdate,
            resets: [.openai: OfferedResets(resets, offer: resetOffer)]))
    }

    static let idleUpdate = UpdateInput(installedVersion: "1.0.40")

    static func updateState(_ phase: UpdatePhase) -> StateMessage {
        let claude = UsageSnapshot(provider: .claude, fetchedAt: now.addingTimeInterval(-120), limits: [
            makeLimit("session", "Session (5h)", 28, resetsAt: now.addingTimeInterval(3 * 3600)),
            makeLimit("weekly_all", "Weekly", 41, resetsAt: now.addingTimeInterval(5 * 86_400))
        ], status: .ok)
        return StateBuilder.build(StateInput(
            now: now, board: UsageBoard(snapshots: [claude]), history: UsageHistory(),
            settings: settings(.windows, [SettingKey.setupShown: .bool(true)], whatsNewSeen: WhatsNewNotes.revision),
            nextRefresh: [.claude: now.addingTimeInterval(180)],
            calendar: utcCalendar, platform: .windows,
            update: UpdateInput(phase: phase, installedVersion: "1.0.40")))
    }

    static let newRelease = ReleaseInfo(
        version: AppVersion("1.0.41")!,
        pageURL: URL(string: "https://github.com/gilador/gas/releases/tag/v1.0.41")!,
        pkgURL: URL(string: "https://github.com/gilador/gas/releases/download/v1.0.41/gas-1.0.41-windows-x64.exe")!,
        checksumURL: URL(string: "https://github.com/gilador/gas/releases/download/v1.0.41/gas-1.0.41-windows-x64.exe.sha256")!)

    static var updateAvailableState: StateMessage { updateState(.available(newRelease)) }
    static var updateDownloadingState: StateMessage { updateState(.downloading(newRelease)) }
    static var updateInstallingState: StateMessage { updateState(.installing(newRelease)) }
    static var updateFailedState: StateMessage { updateState(.failed(newRelease, .checksumMismatch)) }
    static var updateCheckFailedState: StateMessage { updateState(.checkFailed(.http(403))) }
}

extension CLITool {
    /// The Windows install pages, written out so the fixtures also build on a Mac.
    var windowsInstallPageForFixtures: URL {
        self == .claude ? URL(string: "https://code.claude.com/docs/en/setup")! : URL(string: "https://github.com/openai/codex")!
    }
}
