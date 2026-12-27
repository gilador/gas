import XCTest
@testable import UsageCore
@testable import UsageEngine

/// A setup backend whose CLIs, installer and sign-in the test controls; it never runs anything.
final class StubSetupBackend: SetupBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var installedTools: Set<CLITool>
    private var loginAnswers: [CLITool: [LoginStatus]] = [:]
    private var loggedInTools: Set<CLITool>
    private var calls: [String] = []
    var installOutput: ProcessOutput
    var installs: Set<CLITool>
    var installable: Set<CLITool>
    var consoleOpens: Bool
    var markerFolder: URL
    var onInstall: (@Sendable () async -> Void)?
    var version: String?
    var onShellVersion: (@Sendable () async -> Void)?
    var onStartLogin: (@Sendable () async -> Void)?

    init(installed: Set<CLITool> = [], loggedIn: Set<CLITool> = [], installable: Set<CLITool> = [.claude, .codex],
         installOutput: ProcessOutput = ProcessOutput(exitCode: 0, output: ""), installs: Set<CLITool> = [.claude, .codex],
         consoleOpens: Bool = true, markerFolder: URL = temporaryDirectory("markers")) {
        self.installedTools = installed
        self.loggedInTools = loggedIn
        self.installable = installable
        self.installOutput = installOutput
        self.installs = installs
        self.consoleOpens = consoleOpens
        self.markerFolder = markerFolder
    }

    private func record(_ call: String) { lock.lock(); calls.append(call); lock.unlock() }
    var log: [String] { lock.lock(); defer { lock.unlock() }; return calls }

    /// Answers for the next login checks of a tool; after them it answers from the logged-in set.
    func answerLogins(_ tool: CLITool, _ answers: [LoginStatus]) {
        lock.lock(); loginAnswers[tool] = answers; lock.unlock()
    }

    func setLoggedIn(_ tool: CLITool) {
        lock.lock(); loggedInTools.insert(tool); lock.unlock()
    }

    func locate(_ tool: CLITool) async -> URL? {
        record("locate \(tool.rawValue)")
        lock.lock(); defer { lock.unlock() }
        return installedTools.contains(tool) ? URL(fileURLWithPath: #"C:\Users\LEAKHOME\bin\\#(tool.rawValue).exe"#) : nil
    }

    func canInstall(_ tool: CLITool) -> Bool { installable.contains(tool) }

    func installPage(_ tool: CLITool) -> URL? { URL(string: "https://example.com/\(tool.rawValue)") }

    func install(_ tool: CLITool) async -> ProcessOutput {
        record("install \(tool.rawValue)")
        await onInstall?()
        lock.lock(); defer { lock.unlock() }
        if installOutput.exitCode == 0, installs.contains(tool) { installedTools.insert(tool) }
        return installOutput
    }

    func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupLoginProcess)? {
        record("startLogin \(tool.rawValue)")
        await onStartLogin?()
        return StubLogin()
    }

    func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus {
        record("checkLogin \(tool.rawValue)")
        lock.lock(); defer { lock.unlock() }
        if var answers = loginAnswers[tool], !answers.isEmpty {
            let next = answers.removeFirst()
            loginAnswers[tool] = answers
            return next
        }
        return loggedInTools.contains(tool) ? .loggedIn : .loggedOut
    }

    func shellVersion() async -> String? {
        record("shellVersion")
        await onShellVersion?()
        return version
    }

    func openSignIn(_ tool: CLITool, executable: URL) async -> URL? {
        record("openSignIn \(tool.rawValue)")
        return consoleOpens ? markerFolder.appendingPathComponent("sign-in-\(tool.rawValue).done") : nil
    }
}

private struct StubLogin: SetupLoginProcess {
    func terminate() {}
}

final class SetupEngineTests: XCTestCase {
    private func provider(_ id: ProviderID, _ clock: TestClock, status: FetchStatus = .ok) -> ScriptedProvider {
        ScriptedProvider(id, manualMinimumInterval: 0) { _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: id, fetchedAt: clock.now,
                                                 limits: status == .ok ? [makeLimit("session", "Session (5h)", 20)] : [],
                                                 status: status),
                         requestSent: true)
        }
    }

    private func row(_ harness: EngineHarness, _ provider: ProviderID) -> SetupRow? {
        harness.sink.lastState?.setup?.rows.first { $0.provider == provider.rawValue }
    }

    private func storedFlags(_ harness: EngineHarness) -> [ProviderID: Bool] {
        SettingsStore(fileURL: harness.folder.appendingPathComponent("settings.json"), providers: ProviderID.displayOrder)
            .storedProviderFlags
    }

    private func allProviders(_ clock: TestClock, ok: Set<ProviderID>) -> [ScriptedProvider] {
        ProviderID.displayOrder.map { provider($0, clock, status: ok.contains($0) ? .ok : .needsSignIn) }
    }

    func testAFreshInstallShowsOnlyTheInstalledToolAndOffersTheOthers() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude], loggedIn: [.claude], installable: [.claude, .codex, .grok])
        let harness = EngineHarness(providers: allProviders(clock, ok: [.claude]), clock: clock, setupBackend: backend)
        await harness.start()
        let state = harness.sink.lastState
        XCTAssertEqual(state?.providers.map(\.id), ["claude"])
        XCTAssertEqual(storedFlags(harness), [.claude: true, .openai: false, .xai: false, .gemini: false])
        XCTAssertEqual(state?.setup?.rows.map(\.provider), ["claude", "openai", "xai", "gemini"])
        XCTAssertEqual(state?.setup?.rows.map(\.kind), ["ready", "cliMissing", "cliMissing", "cliMissing"])
        XCTAssertEqual(row(harness, .openai)?.buttons.map(\.id), ["setUp"])
        XCTAssertEqual(row(harness, .xai)?.buttons.map(\.id), ["setUp"])
        XCTAssertEqual(state?.setup?.needsAttention, false)
        XCTAssertEqual(state?.firstRun, FirstRunState(ready: true, openSetup: false))
    }

    func testAFreshInstallWithoutAnyToolKeepsTheDefaultsAndAsksForTheSetupWindow() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: allProviders(clock, ok: []), clock: clock, setupBackend: StubSetupBackend())
        await harness.start()
        let state = harness.sink.lastState
        XCTAssertEqual(storedFlags(harness), [:])
        XCTAssertEqual(state?.providers.map(\.id), ["claude", "openai"])
        XCTAssertEqual(state?.setup?.rows.map(\.kind), ["cliMissing", "cliMissing", "cliMissing", "cliMissing"])
        XCTAssertEqual(state?.setup?.rows.map(\.needsAttention), [true, true, false, false])
        XCTAssertEqual(state?.firstRun, FirstRunState(ready: true, openSetup: true))
    }

    func testAnInstalledGrokIsTurnedOnAndRead() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .grok], loggedIn: [.claude, .grok])
        let providers = allProviders(clock, ok: [.claude, .xai])
        let harness = EngineHarness(providers: providers, clock: clock, setupBackend: backend)
        await harness.start()
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude", "xai"])
        XCTAssertEqual(providers[2].fetches, 1)
        XCTAssertEqual(row(harness, .xai)?.kind, "ready")
        XCTAssertEqual(harness.sink.lastState?.firstRun?.openSetup, false)
    }

    func testAnInstalledGeminiToolIsTurnedOnAndRead() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .gemini], loggedIn: [.claude, .gemini])
        let providers = allProviders(clock, ok: [.claude, .gemini])
        let harness = EngineHarness(providers: providers, clock: clock, setupBackend: backend)
        await harness.start()
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude", "gemini"])
        XCTAssertEqual(providers[3].fetches, 1)
        XCTAssertEqual(row(harness, .gemini)?.kind, "ready")
        XCTAssertEqual(storedFlags(harness), [.claude: true, .openai: false, .xai: false, .gemini: true])
        await harness.send(.setProviderEnabled(provider: .gemini, enabled: false))
        XCTAssertEqual(row(harness, .gemini)?.kind, "turnedOff")
        XCTAssertEqual(row(harness, .gemini)?.statusText, "Not used")
        XCTAssertEqual(row(harness, .gemini)?.buttons.map(\.id), ["use"])
    }

    func testALaterLaunchFollowsTheInstalledToolsOnlyForFlagsNobodyChose() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .codex, .grok], loggedIn: [.claude, .codex, .grok])
        let harness = EngineHarness(providers: allProviders(clock, ok: [.claude, .openai, .xai]), clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
            $0.set(SettingKey.providerEnabled(.openai), .bool(false))
        }
        await harness.start()
        XCTAssertEqual(storedFlags(harness), [.claude: true, .openai: false, .xai: true, .gemini: false])
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude", "xai"])
        XCTAssertFalse(backend.log.contains("locate codex"))
    }

    func testAProviderThatWorksStaysOnWhenItsCLIIsNotFound() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.codex])
        let harness = EngineHarness(providers: allProviders(clock, ok: [.claude]), clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
        }
        await harness.start()
        XCTAssertEqual(storedFlags(harness), [.claude: true, .openai: true, .xai: false, .gemini: false])
    }

    func testAStaleOrRateLimitedProviderStaysOnWhenItsCLIIsNotFound() async {
        let clock = TestClock()
        let statuses: [FetchStatus] = [.stale(reason: "offline", fix: .signIn),
                                       .rateLimited(until: clock.now.addingTimeInterval(600), wait: 600)]
        for status in statuses {
            let harness = EngineHarness(providers: [provider(.claude, clock, status: status), provider(.openai, clock, status: .needsSignIn)],
                                        clock: clock, setupBackend: StubSetupBackend(installed: [.grok])) {
                $0.set(SettingKey.setupShown, .bool(true))
            }
            await harness.start()
            XCTAssertEqual(storedFlags(harness), [.claude: true, .openai: false, .xai: true, .gemini: false], "\(status)")
        }
    }

    /// One start of gas on the PC whose settings are in `folder`.
    private func launch(_ folder: URL, installed: Set<CLITool>, ok: Set<ProviderID> = [],
                        configure: (inout SettingsStore) -> Void = { _ in }) async -> EngineHarness {
        let backend = StubSetupBackend(installed: installed, loggedIn: installed)
        let harness = EngineHarness(providers: allProviders(TestClock(), ok: ok), folder: folder, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
            configure(&$0)
        }
        await harness.start()
        return harness
    }

    func testAToolInstalledAfterAnEarlierLaunchTurnsOnAtTheNextStart() async {
        let folder = temporaryDirectory()
        let first = await launch(folder, installed: [.claude], ok: [.claude])
        XCTAssertEqual(storedFlags(first), [.claude: true, .openai: false, .xai: false, .gemini: false])
        let second = await launch(folder, installed: [.claude, .codex], ok: [.claude, .openai])
        XCTAssertEqual(storedFlags(second), [.claude: true, .openai: true, .xai: false, .gemini: false])
        XCTAssertEqual(second.sink.lastState?.providers.map(\.id), ["claude", "openai"])
        XCTAssertEqual(second.sink.lastState?.providers.last?.status.kind, .ok)
        XCTAssertEqual(row(second, .openai)?.kind, "ready")
    }

    func testARemovedToolTurnsOffAtTheNextStartOnceItNoLongerWorks() async {
        let folder = temporaryDirectory()
        _ = await launch(folder, installed: [.claude, .codex], ok: [.claude, .openai])
        let working = await launch(folder, installed: [.claude], ok: [.claude, .openai])
        XCTAssertEqual(storedFlags(working)[.openai], true)
        let gone = await launch(folder, installed: [.claude], ok: [.claude])
        XCTAssertEqual(storedFlags(gone), [.claude: true, .openai: false, .xai: false, .gemini: false])
        XCTAssertEqual(gone.sink.lastState?.providers.map(\.id), ["claude"])
        XCTAssertFalse(gone.sink.lastState?.tray.tooltip.contains("OpenAI") ?? true)
        XCTAssertEqual(row(gone, .openai)?.kind, "cliMissing")
        XCTAssertEqual(row(gone, .openai)?.needsAttention, false)
    }

    func testTheUsersChoicesSurviveAStartInBothDirections() async {
        let folder = temporaryDirectory()
        let first = await launch(folder, installed: [.claude, .codex], ok: [.claude, .openai])
        await first.send(.setup(provider: .openai, action: .dontUse))
        await first.send(.setProviderEnabled(provider: .xai, enabled: true))
        let second = await launch(folder, installed: [.claude, .codex], ok: [.claude, .openai])
        XCTAssertEqual(storedFlags(second), [.claude: true, .openai: false, .xai: true, .gemini: false])
        await second.send(.setup(provider: .openai, action: .use))
        await second.send(.setProviderEnabled(provider: .xai, enabled: false))
        let third = await launch(folder, installed: [.claude, .grok], ok: [.claude])
        XCTAssertEqual(storedFlags(third), [.claude: true, .openai: true, .xai: false, .gemini: false])
    }

    func testAToolSetUpInGasStaysOnWhenItIsRemovedLater() async {
        let folder = temporaryDirectory()
        let first = await launch(folder, installed: [.claude], ok: [.claude])
        await first.send(.setup(provider: .openai, action: .setUp))
        let second = await launch(folder, installed: [.claude], ok: [.claude])
        XCTAssertEqual(storedFlags(second), [.claude: true, .openai: true, .xai: false, .gemini: false])
    }

    func testAFlagFromAnOlderVersionIsTheUsersChoice() async throws {
        let folder = temporaryDirectory()
        try Data(#"{"setupShown":true,"providerEnabled.openai":true,"providerEnabled.xai":false}"#.utf8)
            .write(to: folder.appendingPathComponent("settings.json"))
        let harness = await launch(folder, installed: [.claude, .grok], ok: [.claude])
        XCTAssertEqual(storedFlags(harness), [.claude: true, .openai: true, .xai: false, .gemini: false])
    }

    func testAStartThatWouldTurnEverythingOffChangesNothing() async {
        let folder = temporaryDirectory()
        _ = await launch(folder, installed: [.claude], ok: [.claude])
        let nothing = await launch(folder, installed: [])
        XCTAssertEqual(storedFlags(nothing), [.claude: true, .openai: false, .xai: false, .gemini: false])
        XCTAssertEqual(nothing.sink.lastState?.providers.map(\.id), ["claude"])
        let later = await launch(folder, installed: [.codex], ok: [.openai])
        XCTAssertEqual(storedFlags(later), [.claude: false, .openai: true, .xai: false, .gemini: false])
    }

    func testSettingUpTheFirstToolTurnsTheMissingOnesOff() async {
        let clock = TestClock()
        let backend = StubSetupBackend(loggedIn: [.grok], installable: [.claude, .codex, .grok], installs: [.grok])
        let providers = allProviders(clock, ok: [.xai])
        let harness = EngineHarness(providers: providers, clock: clock, setupBackend: backend)
        await harness.start()
        XCTAssertEqual(providers[2].fetches, 0)
        await harness.send(.setup(provider: .xai, action: .setUp))
        XCTAssertEqual(row(harness, .xai)?.kind, "ready")
        XCTAssertGreaterThan(providers[2].fetches, 0)
        XCTAssertEqual(storedFlags(harness), [.claude: false, .openai: false, .xai: true, .gemini: false])
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["xai"])
        XCTAssertEqual(harness.sink.lastState?.setup?.rows.map(\.kind), ["cliMissing", "cliMissing", "ready", "cliMissing"])
        XCTAssertEqual(harness.sink.lastState?.setup?.needsAttention, false)
    }

    func testAFailedInstallLeavesTheProviderOff() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude], loggedIn: [.claude], installable: [.grok],
                                       installOutput: ProcessOutput(exitCode: 1, output: InstallText.failed))
        let harness = EngineHarness(providers: allProviders(clock, ok: [.claude]), clock: clock, setupBackend: backend)
        await harness.start()
        await harness.send(.setup(provider: .xai, action: .setUp))
        XCTAssertEqual(row(harness, .xai)?.kind, "installFailed")
        XCTAssertEqual(row(harness, .xai)?.needsAttention, false)
        XCTAssertEqual(storedFlags(harness)[.xai], false)
    }

    func testTurningAProviderOffInSettingsUpdatesItsRow() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .codex], loggedIn: [.claude, .codex])
        let harness = EngineHarness(providers: allProviders(clock, ok: [.claude, .openai]), clock: clock, setupBackend: backend)
        await harness.start()
        XCTAssertEqual(row(harness, .openai)?.kind, "ready")
        await harness.send(.setProviderEnabled(provider: .openai, enabled: false))
        XCTAssertEqual(row(harness, .openai)?.kind, "turnedOff")
        XCTAssertEqual(row(harness, .openai)?.buttons.map(\.id), ["use"])
        await harness.send(.setProviderEnabled(provider: .claude, enabled: false))
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude"])
        XCTAssertEqual(row(harness, .claude)?.kind, "ready")
    }

    func testFirstRunInspectsAfterTheFirstRefreshAndAsksForTheSetupWindow() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .codex], loggedIn: [.codex])
        let harness = EngineHarness(providers: [provider(.claude, clock, status: .needsSignIn), provider(.openai, clock)],
                                    clock: clock, setupBackend: backend)
        await harness.start()
        let state = harness.sink.lastState
        XCTAssertEqual(state?.firstRun, FirstRunState(ready: true, openSetup: true))
        XCTAssertEqual(state?.setup?.needsAttention, true)
        XCTAssertEqual(row(harness, .claude)?.kind, "notLoggedIn")
        XCTAssertEqual(row(harness, .claude)?.buttons.map(\.id), ["setUp", "dontUse"])
        XCTAssertEqual(row(harness, .openai)?.kind, "ready")
        XCTAssertEqual(row(harness, .openai)?.title, "OpenAI — ready")
        XCTAssertEqual(state?.setup?.rows.map(\.provider), ["claude", "openai", "xai", "gemini"])
        XCTAssertEqual(harness.sink.states.first?.firstRun, FirstRunState(ready: false, openSetup: false))

        await harness.send(.setSetting(key: SettingKey.setupShown, value: .bool(true)))
        XCTAssertNil(harness.sink.lastState?.firstRun)
        XCTAssertEqual(harness.sink.lastState?.settings[SettingKey.setupShown], .bool(true))
    }

    func testFirstRunWithEverythingReadyDoesNotOpenTheWindow() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .codex], loggedIn: [.claude, .codex])
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock,
                                    setupBackend: backend)
        await harness.start()
        XCTAssertEqual(harness.sink.lastState?.firstRun, FirstRunState(ready: true, openSetup: false))
        XCTAssertEqual(harness.sink.lastState?.setup?.needsAttention, false)
    }

    func testOnceEveryProviderIsChosenNothingIsInspectedUntilTheUIAsks() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .codex], loggedIn: [.claude, .codex])
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock,
                                    setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
            for provider in ProviderID.displayOrder { $0.set(SettingKey.providerEnabled(provider), .bool(provider != .xai)) }
        }
        await harness.start()
        XCTAssertTrue(backend.log.isEmpty)
        XCTAssertNil(harness.sink.lastState?.firstRun)
        XCTAssertEqual(row(harness, .claude)?.kind, "checking")
        XCTAssertEqual(row(harness, .claude)?.statusText, "Checking…")
        XCTAssertEqual(harness.sink.lastState?.setup?.busy, true)

        await harness.send(.setupInspect)
        XCTAssertEqual(harness.sink.lastState?.setup?.rows.map(\.kind), ["ready", "ready", "cliMissing", "cliMissing"])
        XCTAssertEqual(harness.sink.lastState?.setup?.busy, false)
    }

    func testSetUpInstallsSignsInAndReadsUsage() async {
        let clock = TestClock()
        let claudeStatus = StatusBox(.needsSignIn)
        let claude = ScriptedProvider(.claude, manualMinimumInterval: 0) { _ in
            let status = claudeStatus.value
            return FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: clock.now,
                                                        limits: status == .ok ? [makeLimit("session", "Session (5h)", 10)] : [],
                                                        status: status), requestSent: true)
        }
        let backend = StubSetupBackend(installed: [.codex], loggedIn: [.codex])
        let harness = EngineHarness(providers: [claude, provider(.openai, clock)], clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
        }
        await harness.start()
        backend.answerLogins(.claude, [.loggedOut, .loggedOut, .loggedIn])
        claudeStatus.value = .ok
        let sink = harness.sink
        let seen = { @Sendable (kind: String) async -> SetupRow? in
            for _ in 0..<10_000 {
                if let row = sink.states.compactMap({ $0.setup?.rows.first { $0.provider == "claude" } }).last(where: { $0.kind == kind }) {
                    return row
                }
                await Task.yield()
            }
            return nil
        }
        let installing = RowBox()
        let waiting = RowBox()
        backend.onInstall = { installing.row = await seen("installing") }
        backend.onStartLogin = { waiting.row = await seen("waitingForSignIn") }
        await harness.send(.setup(provider: .claude, action: .setUp))

        XCTAssertEqual(row(harness, .claude)?.kind, "ready")
        XCTAssertEqual(installing.row?.busy, true)
        XCTAssertEqual(installing.row?.statusText, "Installing…")
        XCTAssertEqual(installing.row?.buttons, [])
        XCTAssertEqual(harness.sink.states.compactMap(\.setup).first { $0.rows.contains { $0.kind == "installing" } }?.busy, true)
        XCTAssertEqual(waiting.row?.statusText, "Waiting for sign-in in your browser…")
        XCTAssertTrue(backend.log.contains("install claude"))
        XCTAssertTrue(backend.log.contains("startLogin claude"))
        XCTAssertEqual(harness.sink.lastState?.providers.first?.status.kind, .ok)
    }

    func testAFailedInstallShowsGasTextOnlyAndOffersTheInstallPage() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installOutput: ProcessOutput(exitCode: 1, output: "LEAKSERVERTEXT C:\\Users\\LEAKHOME"))
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock,
                                    setupBackend: backend) { $0.set(SettingKey.setupShown, .bool(true)) }
        await harness.start()
        await harness.send(.setup(provider: .claude, action: .setUp))
        let claude = row(harness, .claude)
        XCTAssertEqual(claude?.kind, "installFailed")
        XCTAssertEqual(claude?.statusText, "Install failed: the installer stopped with an error")
        XCTAssertEqual(claude?.buttons.map(\.id), ["tryAgain", "openInstallPage", "dontUse"])
        XCTAssertEqual(claude?.installPageUrl, "https://example.com/claude")
        XCTAssertEqual(claude?.needsAttention, true)
    }

    func testInstallIsRecorded() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installOutput: ProcessOutput(exitCode: 1, output: InstallText.failed))
        backend.version = "5.1.26100.1"
        let store = SetupTraceStore()
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock,
                                    setupBackend: backend, traceStore: store) { $0.set(SettingKey.setupShown, .bool(true)) }
        await harness.start()
        await harness.send(.setup(provider: .openai, action: .setUp))
        let record = store.installs[.codex]
        XCTAssertEqual(record?.exitCode, 1)
        XCTAssertEqual(record?.outcome, .failed)
        XCTAssertEqual(record?.method, "irm | iex")
        XCTAssertEqual(record?.shellVersion, "5.1.26100.1")
        XCTAssertEqual(backend.log.filter { $0.hasPrefix("install") || $0 == "shellVersion" }, ["install codex", "shellVersion"])
    }

    func testGeminisInstallIsRecordedLikeTheOthers() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installable: [.gemini], installOutput: ProcessOutput(exitCode: 1, output: InstallText.failed))
        backend.version = "5.1.26100.1"
        let store = SetupTraceStore()
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.gemini, clock)], clock: clock,
                                    setupBackend: backend, traceStore: store) {
            $0.set(SettingKey.setupShown, .bool(true))
            $0.set(SettingKey.providerEnabled(.gemini), .bool(true))
        }
        await harness.start()
        await harness.send(.setup(provider: .gemini, action: .setUp))
        let record = store.installs[.gemini]
        XCTAssertEqual(record?.method, "irm | iex")
        XCTAssertEqual(record?.exitCode, 1)
        XCTAssertEqual(record?.outcome, .failed)
        XCTAssertEqual(record?.shellVersion, "5.1.26100.1")
    }

    func testInstallSecondsCoverTheInstallOnly() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installOutput: ProcessOutput(exitCode: 1, output: InstallText.failed))
        backend.version = "5.1.26100.1"
        backend.onInstall = { clock.advance(14) }
        backend.onShellVersion = { clock.advance(10) }
        let store = SetupTraceStore()
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock,
                                    setupBackend: backend, traceStore: store) { $0.set(SettingKey.setupShown, .bool(true)) }
        await harness.start()
        let before = clock.now
        await harness.send(.setup(provider: .openai, action: .setUp))
        XCTAssertEqual(store.installs[.codex]?.seconds, 14)
        XCTAssertEqual(store.installs[.codex]?.startedAt, before)
    }

    func testNotStartedIsRecorded() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installable: [])
        backend.version = "5.1.26100.1"
        let store = SetupTraceStore()
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock,
                                    setupBackend: backend, traceStore: store) { $0.set(SettingKey.setupShown, .bool(true)) }
        await harness.start()
        await harness.send(.setup(provider: .openai, action: .setUp))
        XCTAssertEqual(store.installs[.codex]?.outcome, .notStarted)
        XCTAssertNil(store.installs[.codex]?.exitCode)
        XCTAssertNil(store.installs[.codex]?.shellVersion)
        XCTAssertFalse(backend.log.contains("shellVersion"))
    }

    func testShellVersionIsValidated() {
        XCTAssertEqual(ShellVersion.parse("5.1.26100.1\r\n"), "5.1.26100.1")
        for bad in ["", "5.1 beta", "x"] { XCTAssertNil(ShellVersion.parse(bad)) }
    }

    func testDontUseTurnsTheProviderOffAndUseTurnsItBackOn() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .codex], loggedIn: [.codex])
        let openai = provider(.openai, clock)
        let harness = EngineHarness(providers: [provider(.claude, clock), openai], clock: clock, setupBackend: backend)
        await harness.start()
        await harness.send(.setup(provider: .claude, action: .dontUse))
        XCTAssertEqual(harness.sink.lastState?.settings[SettingKey.providerEnabled(.claude)], .bool(false))
        XCTAssertEqual(row(harness, .claude)?.kind, "turnedOff")
        XCTAssertEqual(row(harness, .claude)?.statusText, "Not used")
        XCTAssertEqual(row(harness, .claude)?.tone, .muted)
        XCTAssertEqual(row(harness, .claude)?.buttons.map(\.id), ["use"])
        XCTAssertEqual(harness.sink.lastState?.setup?.needsAttention, false)
        XCTAssertEqual(harness.sink.lastState?.firstRun?.openSetup, false)

        await harness.send(.setup(provider: .openai, action: .dontUse))
        XCTAssertEqual(harness.sink.lastState?.settings[SettingKey.providerEnabled(.openai)], .bool(true))
        XCTAssertEqual(row(harness, .openai)?.kind, "ready")

        await harness.send(.setup(provider: .claude, action: .use))
        XCTAssertEqual(harness.sink.lastState?.settings[SettingKey.providerEnabled(.claude)], .bool(true))
        XCTAssertEqual(row(harness, .claude)?.kind, "notLoggedIn")
    }

    func testDontUseOnAMissingToolLeavesTheRowThatInstallsIt() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: allProviders(clock, ok: []), clock: clock, setupBackend: StubSetupBackend())
        await harness.start()
        await harness.send(.setup(provider: .openai, action: .dontUse))
        XCTAssertEqual(storedFlags(harness), [.openai: false])
        XCTAssertEqual(row(harness, .openai)?.kind, "cliMissing")
        XCTAssertEqual(row(harness, .openai)?.buttons.map(\.id), ["setUp"])
        XCTAssertEqual(row(harness, .openai)?.needsAttention, false)
        await harness.send(.setup(provider: .claude, action: .dontUse))
        XCTAssertEqual(harness.sink.lastState?.settings[SettingKey.providerEnabled(.claude)], .bool(true))
    }

    func testTheLastEnabledProviderOffersNoDontUse() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock,
                                    setupBackend: StubSetupBackend()) {
            $0.set(SettingKey.providerEnabled(.openai), .bool(false))
        }
        await harness.start()
        XCTAssertEqual(row(harness, .claude)?.buttons.map(\.id), ["setUp"])
        XCTAssertEqual(row(harness, .openai)?.buttons.map(\.id), ["setUp"])
    }

    func testCancelStopsTheRows() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .codex])
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock,
                                    setupBackend: backend)
        await harness.start()
        await harness.send(.setup(provider: nil, action: .cancel))
        XCTAssertEqual(harness.sink.lastState?.setup?.rows.map(\.kind), ["cancelled", "cancelled", "cancelled", "cancelled"])
        XCTAssertEqual(row(harness, .claude)?.statusText, "Setup stopped")
        XCTAssertEqual(row(harness, .claude)?.buttons.map(\.id), ["tryAgain", "dontUse"])
    }

    func testSignInWithoutTheCLIAsksForTheSetupWindow() async {
        let clock = TestClock()
        let backend = StubSetupBackend()
        let harness = EngineHarness(providers: [provider(.claude, clock, status: .needsSignIn), provider(.openai, clock)],
                                    clock: clock, setupBackend: backend) { $0.set(SettingKey.setupShown, .bool(true)) }
        await harness.start()
        XCTAssertEqual(harness.sink.lastState?.setup?.openRequest, 0)
        await harness.send(.signIn(provider: .claude))
        XCTAssertEqual(harness.sink.lastState?.setup?.openRequest, 1)
        XCTAssertEqual(row(harness, .claude)?.kind, "cliMissing")
        XCTAssertFalse(backend.log.contains("openSignIn claude"))
    }

    func testSignInThatCannotOpenAConsoleAsksForTheSetupWindow() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude, .codex], consoleOpens: false)
        let harness = EngineHarness(providers: [provider(.claude, clock, status: .needsSignIn), provider(.openai, clock)],
                                    clock: clock, setupBackend: backend) { $0.set(SettingKey.setupShown, .bool(true)) }
        await harness.start()
        await harness.send(.signIn(provider: .claude))
        XCTAssertTrue(backend.log.contains("openSignIn claude"))
        XCTAssertEqual(harness.sink.lastState?.setup?.openRequest, 1)
    }

    func testSignInWatchesTheLoginAndRefreshesWhenItSucceeds() async throws {
        let clock = TestClock()
        let status = StatusBox(.needsSignIn)
        let claude = ScriptedProvider(.claude, manualMinimumInterval: 0) { _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: clock.now, limits: [], status: status.value),
                         requestSent: true)
        }
        let backend = StubSetupBackend(installed: [.claude, .codex])
        let harness = EngineHarness(providers: [claude, provider(.openai, clock)], clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
        }
        await harness.start()
        let fetches = claude.fetches
        backend.answerLogins(.claude, [.loggedOut, .loggedOut, .loggedIn])
        status.value = .ok
        await harness.send(.signIn(provider: .claude))
        XCTAssertTrue(backend.log.contains("openSignIn claude"))
        XCTAssertEqual(claude.fetches, fetches + 1)
        XCTAssertEqual(harness.sink.lastState?.setup?.openRequest, 0)
        XCTAssertEqual(harness.sink.lastState?.providers.first?.status.kind, .ok)
    }

    func testASignInRightAfterARefreshUpdatesAtOnce() async {
        let clock = TestClock()
        let status = StatusBox(.stale(reason: "Unauthorized — open Claude Code to refresh", fix: .signIn))
        let claude = ScriptedProvider(.claude) { _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: clock.now, limits: [], status: status.value),
                         requestSent: true)
        }
        let backend = StubSetupBackend(installed: [.claude, .codex])
        let harness = EngineHarness(providers: [claude, provider(.openai, clock)], clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
        }
        await harness.start()
        let fetches = claude.fetches
        backend.answerLogins(.claude, [.loggedIn, .loggedOut, .loggedIn, .loggedIn])
        status.value = .ok
        await harness.send(.signIn(provider: .claude))
        XCTAssertEqual(claude.fetches, fetches + 1)
        XCTAssertEqual(harness.sink.lastState?.providers.first?.status.kind, .ok)
    }

    func testTheSetupRowSignsInAgainWhileTheCLIStillReportsTheOldAccount() async {
        let clock = TestClock()
        let status = StatusBox(.stale(reason: "Couldn't renew — sign in to Claude Code", fix: .signIn))
        let claude = ScriptedProvider(.claude, manualMinimumInterval: 0) { _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: clock.now, limits: [], status: status.value),
                         requestSent: true)
        }
        let backend = StubSetupBackend(installed: [.claude, .codex])
        let harness = EngineHarness(providers: [claude, provider(.openai, clock)], clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
        }
        await harness.start()
        await harness.send(.setupInspect)
        XCTAssertEqual(row(harness, .claude)?.kind, "signInNeeded")
        XCTAssertEqual(row(harness, .claude)?.buttons.map(\.label), ["Sign in", "Try again", "Don't use"])
        backend.answerLogins(.claude, [.loggedIn, .loggedOut, .loggedIn, .loggedIn])
        status.value = .ok
        await harness.send(.setup(provider: .claude, action: .setUp))
        XCTAssertTrue(backend.log.contains("openSignIn claude"))
        XCTAssertFalse(backend.log.contains("startLogin claude"))
        XCTAssertEqual(row(harness, .claude)?.kind, "ready")
    }

    func testGrokCanBeSetUpWhileItIsOff() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installable: [.claude, .codex, .grok], installs: [.claude, .codex, .grok])
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.xai, clock, status: .needsSignIn)],
                                    clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
        }
        await harness.start()
        await harness.send(.setupInspect)
        XCTAssertEqual(row(harness, .xai)?.kind, "cliMissing")
        XCTAssertEqual(row(harness, .xai)?.name, "xAI")
        XCTAssertEqual(row(harness, .xai)?.buttons.map(\.id), ["setUp"])
        XCTAssertFalse(harness.sink.lastState?.setup?.rows.last?.needsAttention ?? true)
        await harness.send(.setup(provider: .xai, action: .setUp))
        XCTAssertTrue(backend.log.contains("install grok"))
        XCTAssertTrue(backend.log.contains("startLogin grok"))
        XCTAssertEqual(harness.sink.lastState?.settings["providerEnabled.xai"], .bool(true))
        XCTAssertTrue(row(harness, .xai)?.buttons.contains { $0.id == "dontUse" } ?? false)
        await harness.send(.setup(provider: .xai, action: .dontUse))
        XCTAssertEqual(row(harness, .xai)?.kind, "turnedOff")
        XCTAssertEqual(harness.sink.lastState?.settings["providerEnabled.xai"], .bool(false))
    }

    func testGeminiInstallsThenOpensItsSignIn() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installable: [.claude, .codex, .gemini], installs: [.claude, .codex, .gemini])
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.gemini, clock)],
                                    clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
            $0.set(SettingKey.providerEnabled(.gemini), .bool(true))
        }
        await harness.start()
        await harness.send(.setupInspect)
        XCTAssertEqual(row(harness, .gemini)?.buttons.map(\.id), ["setUp", "dontUse"])
        backend.answerLogins(.gemini, [.loggedOut, .loggedIn])
        let sink = harness.sink
        let waiting = RowBox()
        backend.onStartLogin = {
            for _ in 0..<10_000 {
                if let row = sink.states.compactMap({ $0.setup?.rows.first { $0.provider == "gemini" } })
                    .last(where: { $0.kind == "waitingForSignIn" }) {
                    waiting.row = row
                    return
                }
                await Task.yield()
            }
        }
        await harness.send(.setup(provider: .gemini, action: .setUp))
        XCTAssertTrue(backend.log.contains("install gemini"))
        XCTAssertTrue(backend.log.contains("startLogin gemini"))
        XCTAssertEqual(waiting.row?.statusText, "Waiting for sign-in in PowerShell and your browser…")
        XCTAssertEqual(row(harness, .gemini)?.kind, "ready")
    }

    func testGeminiCanBeSetUpWhileItIsOff() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.claude], installable: [.gemini], installs: [.gemini])
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.gemini, clock)], clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
        }
        await harness.start()
        await harness.send(.setupInspect)
        XCTAssertEqual(row(harness, .gemini)?.kind, "cliMissing")
        XCTAssertEqual(row(harness, .gemini)?.statusText,
                       "Antigravity CLI is not installed. Set up downloads Google's official installer and opens the sign-in page.")
        XCTAssertEqual(row(harness, .gemini)?.buttons.map(\.id), ["setUp"])
        XCTAssertEqual(row(harness, .gemini)?.needsAttention, false)
        backend.answerLogins(.gemini, [.loggedOut, .loggedIn])
        await harness.send(.setup(provider: .gemini, action: .setUp))
        XCTAssertTrue(backend.log.contains("install gemini"))
        XCTAssertEqual(row(harness, .gemini)?.kind, "ready")
        XCTAssertEqual(harness.sink.lastState?.settings["providerEnabled.gemini"], .bool(true))
    }

    func testGeminiSignInOpensItsConsoleLikeTheOthers() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.gemini])
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.gemini, clock, status: .needsSignIn)],
                                    clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
            $0.set(SettingKey.providerEnabled(.gemini), .bool(true))
        }
        await harness.start()
        backend.answerLogins(.gemini, [.loggedOut, .loggedIn])
        await harness.send(.signIn(provider: .gemini))
        XCTAssertTrue(backend.log.contains("openSignIn gemini"))
        XCTAssertTrue(backend.log.contains("checkLogin gemini"))
    }

    func testGrokSignInOpensItsConsoleLikeTheOthers() async {
        let clock = TestClock()
        let backend = StubSetupBackend(installed: [.grok])
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.xai, clock, status: .needsSignIn)],
                                    clock: clock, setupBackend: backend) {
            $0.set(SettingKey.setupShown, .bool(true))
            $0.set(SettingKey.providerEnabled(.xai), .bool(true))
        }
        await harness.start()
        backend.answerLogins(.grok, [.loggedOut, .loggedIn])
        await harness.send(.signIn(provider: .xai))
        XCTAssertTrue(backend.log.contains("openSignIn grok"))
        XCTAssertTrue(backend.log.contains("checkLogin grok"))
    }
}

final class RowBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SetupRow?
    var row: SetupRow? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: FetchStatus
    init(_ value: FetchStatus) { stored = value }
    var value: FetchStatus {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

final class SetupRowsTests: XCTestCase {
    private let now = ProtocolFixtures.now

    private func rows(_ states: [ProviderID: SetupState], canInstall: Set<ProviderID> = [.claude, .openai],
                      settings: SettingsStore = ProtocolFixtures.settings(.windows)) -> SetupBlock {
        SetupRows.block(SetupInput(rows: states, canInstall: canInstall,
                                   installPages: [.claude: URL(string: "https://code.claude.com/docs/en/setup")!]),
                        settings: settings, platform: .windows, now: now, calendar: utcCalendar)
    }

    func testEachStateHasTheMacTextAndButtons() {
        let cases: [(SetupState, String, [String])] = [
            (.ready, "Ready", []),
            (.cliMissing, "Claude Code is not installed. Set up downloads Anthropic's official installer and opens the sign-in page.", ["setUp", "dontUse"]),
            (.notLoggedIn, "Not logged in. Sign in opens the sign-in page in your browser.", ["setUp", "dontUse"]),
            (.rateLimited(now.addingTimeInterval(25 * 60)), "Server busy — next try at 12:25 PM", ["dontUse"]),
            (.readError("Network unavailable — retrying"), "Can't read usage: Network unavailable — retrying", ["tryAgain", "dontUse"]),
            (.readError("LEAKSERVERTEXT"), "Can't read usage: Couldn't read usage data", ["tryAgain", "dontUse"]),
            (.readError("Keychain access denied"), "Can't read usage: Sign-in file access denied", ["tryAgain", "dontUse"]),
            (.signInNeeded("Couldn't renew — sign in to Claude Code"), "Can't read usage: Couldn't renew — sign in to Claude Code",
             ["setUp", "tryAgain", "dontUse"]),
            (.signInNeeded("LEAKSERVERTEXT"), "Can't read usage: Couldn't read usage data", ["setUp", "tryAgain", "dontUse"]),
            (.turnedOff, "Not used", ["use"]),
            (.installing, "Installing…", []),
            (.waitingForSignIn, "Waiting for sign-in in your browser…", []),
            (.readingUsage, "Reading usage…", []),
            (.installFailed("LEAK"), "Install failed: the installer stopped with an error", ["tryAgain", "openInstallPage", "dontUse"]),
            (.installFailed(InstallText.timedOut), "Install failed: the installer took too long", ["tryAgain", "openInstallPage", "dontUse"]),
            (.binaryNotFound, "Installed, but gas can't find it", ["tryAgain", "dontUse"]),
            (.loginTimedOut, "Sign-in not finished", ["setUp", "dontUse"]),
            (.loginCheckFailed, "Can't check the login", ["tryAgain", "dontUse"]),
            (.cancelled, "Setup stopped", ["tryAgain", "dontUse"])
        ]
        for (state, text, buttons) in cases {
            let row = rows([.claude: state]).rows[0]
            XCTAssertEqual(row.statusText, text, "\(state)")
            XCTAssertEqual(row.buttons.map(\.id), buttons, "\(state)")
            XCTAssertEqual(row.busy, [.installing, .waitingForSignIn, .readingUsage].contains(state), "\(state)")
            XCTAssertEqual(row.needsAttention, state.needsUserAction, "\(state)")
        }
        let labels = rows([.claude: .notLoggedIn, .openai: .cliMissing]).rows.flatMap(\.buttons).map(\.label)
        XCTAssertEqual(labels, ["Sign in", "Don't use", "Set up", "Don't use"])
        XCTAssertEqual(rows([.openai: .cliMissing]).rows[1].statusText,
                       "Codex CLI is not installed. Set up downloads OpenAI's official installer and opens the sign-in page.")
    }

    func testAToolWithoutAnInstallerOffersItsInstallPage() {
        let row = rows([.claude: .cliMissing], canInstall: []).rows[0]
        XCTAssertEqual(row.statusText, "Claude Code is not installed. Install it from Anthropic's install page, then choose Try again.")
        XCTAssertEqual(row.buttons.map(\.id), ["openInstallPage", "tryAgain", "dontUse"])
        XCTAssertEqual(row.installPageUrl, "https://code.claude.com/docs/en/setup")
        XCTAssertNil(rows([.claude: .cliMissing]).rows[0].installPageUrl)
    }

    func testGrokRowsReadNaturallyOnWindows() {
        let on = ProtocolFixtures.settings(.windows, [SettingKey.providerEnabled(.xai): .bool(true)])
        func xai(_ state: SetupState) -> SetupRow {
            rows([.xai: state], canInstall: [.claude, .openai, .xai], settings: on).rows[2]
        }
        XCTAssertEqual(xai(.cliMissing).statusText,
                       "Grok CLI is not installed. Set up downloads xAI's official installer and opens the sign-in page.")
        XCTAssertEqual(xai(.cliMissing).buttons.map(\.label), ["Set up", "Don't use"])
        XCTAssertEqual(xai(.notLoggedIn).statusText, "Not logged in. Sign in opens the sign-in page in your browser.")
        XCTAssertEqual(xai(.notLoggedIn).buttons.map(\.label), ["Sign in", "Don't use"])
        XCTAssertEqual(xai(.ready).title, "xAI — ready")
        XCTAssertEqual(xai(.ready).buttons, [])
        XCTAssertEqual(xai(.readError("Can't read Grok sign-in")).statusText, "Can't read usage: Can't read Grok sign-in")
        XCTAssertEqual(xai(.readError("Keychain access denied")).statusText, "Can't read usage: Sign-in file access denied")
        XCTAssertEqual(xai(.loginCheckFailed).statusText, "Can't check the login")
        for state: SetupState in [.cliMissing, .notLoggedIn, .ready, .readError("Can't read Grok sign-in"), .loginCheckFailed] {
            XCTAssertFalse(xai(state).statusText.contains("Terminal"), "\(state)")
        }
    }

    func testGeminiRowsOnWindowsNameAntigravityCLIAndPowerShell() {
        let on = ProtocolFixtures.settings(.windows, [SettingKey.providerEnabled(.gemini): .bool(true)])
        let page = URL(string: "https://antigravity.google/download")!
        func gemini(_ state: SetupState) -> SetupRow {
            SetupRows.block(SetupInput(rows: [.gemini: state], canInstall: [.claude, .openai, .gemini],
                                       installPages: [.gemini: page]),
                            settings: on, platform: .windows, now: now, calendar: utcCalendar).rows[3]
        }
        XCTAssertEqual(gemini(.cliMissing).provider, "gemini")
        XCTAssertEqual(gemini(.cliMissing).statusText,
                       "Antigravity CLI is not installed. Set up downloads Google's official installer and opens the sign-in page.")
        XCTAssertEqual(gemini(.cliMissing).buttons.map(\.id), ["setUp", "dontUse"])
        XCTAssertNil(gemini(.cliMissing).installPageUrl)
        XCTAssertEqual(gemini(.notLoggedIn).statusText,
                       "Not logged in. Sign in opens agy or Gemini CLI in PowerShell so you can sign in with Google.")
        XCTAssertEqual(gemini(.notLoggedIn).buttons.map(\.label), ["Sign in", "Don't use"])
        XCTAssertEqual(gemini(.waitingForSignIn).statusText, "Waiting for sign-in in PowerShell and your browser…")
        XCTAssertEqual(gemini(.installFailed(InstallText.failed)).buttons.map(\.id), ["tryAgain", "openInstallPage", "dontUse"])
        XCTAssertEqual(gemini(.installFailed(InstallText.failed)).installPageUrl, "https://antigravity.google/download")
        XCTAssertEqual(gemini(.readError("Open agy to renew its sign-in")).statusText, "Can't read usage: Open agy to renew its sign-in")
        XCTAssertEqual(gemini(.ready).title, "Gemini — ready")
        for state: SetupState in [.cliMissing, .notLoggedIn, .waitingForSignIn, .ready, .loginCheckFailed] {
            XCTAssertFalse(gemini(state).statusText.contains("Terminal"), "\(state)")
        }
    }

    func testEveryProviderHasARowWhetherItIsOnOrOff() {
        let block = rows([.claude: .ready, .openai: .ready, .xai: .turnedOff])
        XCTAssertEqual(block.rows.map(\.provider), ["claude", "openai", "xai", "gemini"])
        XCTAssertEqual(block.rows[2].buttons.map(\.id), ["use"])
        let off = ProtocolFixtures.settings(.windows, [SettingKey.providerEnabled(.openai): .bool(false)])
        XCTAssertEqual(rows([.openai: .turnedOff], settings: off).rows.map(\.provider), ["claude", "openai", "xai", "gemini"])
    }

    func testAnOffProviderWithoutItsToolOffersSetUpAndNeedsNoAttention() {
        let xai = rows([.claude: .ready, .openai: .ready, .xai: .cliMissing], canInstall: [.xai])
        XCTAssertEqual(xai.rows[2].buttons.map(\.id), ["setUp"])
        XCTAssertFalse(xai.needsAttention)
        XCTAssertEqual(rows([.xai: .cliMissing], canInstall: []).rows[2].buttons.map(\.id), ["tryAgain"])
    }

    func testTheBlockNeedsAttentionOnlyForEnabledProviders() {
        XCTAssertTrue(rows([.claude: .notLoggedIn, .openai: .ready]).needsAttention)
        let off = ProtocolFixtures.settings(.windows, [SettingKey.providerEnabled(.claude): .bool(false)])
        XCTAssertFalse(rows([.claude: .notLoggedIn, .openai: .ready], settings: off).needsAttention)
        let block = rows([.claude: .ready, .openai: .readingUsage])
        XCTAssertTrue(block.busy)
        XCTAssertEqual(block.title, "Set up providers")
        XCTAssertEqual(block.subtitle, "Connect the tools gas uses to read your usage.")
        XCTAssertEqual(block.doneLabel, "Done")
        XCTAssertEqual(block.rows[0].tone, .ready)
    }
}

final class SetupCommandDecodingTests: XCTestCase {
    func testSetupCommandsDecode() {
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"setup","provider":"claude","action":"setUp"}"#),
                       .setup(provider: .claude, action: .setUp))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"setup","provider":"openai","action":"dontUse"}"#),
                       .setup(provider: .openai, action: .dontUse))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"setup","action":"cancel"}"#), .setup(provider: nil, action: .cancel))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"setupInspect"}"#), .setupInspect)
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"signIn","provider":"claude"}"#), .signIn(provider: .claude))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"setup","provider":"gemini","action":"setUp"}"#),
                       .setup(provider: .gemini, action: .setUp))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"signIn","provider":"gemini"}"#), .signIn(provider: .gemini))
        for line in [#"{"type":"setup","action":"setUp"}"#, #"{"type":"setup","provider":"claude"}"#,
                     #"{"type":"setup","provider":"claude","action":"install"}"#,
                     #"{"type":"setup","provider":"copilot","action":"cancel"}"#,
                     #"{"type":"signIn"}"#, #"{"type":"signIn","provider":"C:\\evil.exe"}"#] {
            XCTAssertNil(MessageCodec.decodeInbound(line), line)
        }
        for message: InboundMessage in [.setup(provider: .claude, action: .tryAgain), .setup(provider: nil, action: .cancel),
                                        .setupInspect, .signIn(provider: .openai)] {
            XCTAssertEqual(MessageCodec.decodeInbound(MessageCodec.encodeInbound(message)), message)
        }
    }
}
