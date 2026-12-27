import Foundation
import UsageCore

/// The setup rows as the engine last heard of them; written on the main actor, read by the engine.
public final class SetupBoard: @unchecked Sendable {
    private let lock = NSLock()
    private var storedRows: [ProviderID: SetupState] = [:]
    private var storedVersion = 0

    public init() {}

    public var rows: [ProviderID: SetupState] { lock.lock(); defer { lock.unlock() }; return storedRows }
    public var version: Int { lock.lock(); defer { lock.unlock() }; return storedVersion }

    func set(_ provider: ProviderID, _ state: SetupState) {
        lock.lock(); defer { lock.unlock() }
        storedRows[provider] = state
        storedVersion += 1
    }
}

/// What the Mac app's `SetupModel` does, for the engine: one `SetupFlow` per CLI, plus the sign-in console.
@MainActor
final class SetupCenter {
    typealias Refresh = @Sendable (_ provider: ProviderID, _ afterSignIn: Bool) async -> FetchStatus?
    typealias TurnOn = @Sendable (ProviderID) async -> Void
    typealias Changed = @Sendable () -> Void

    private let backend: any SetupBackend
    private let board: SetupBoard
    private let tools: [CLITool]
    private let changed: Changed
    private var flows: [ProviderID: SetupFlow] = [:]
    private let signIns: SignInWatcher
    private let sleep: @Sendable (TimeInterval) async -> Void

    init(tools: [CLITool], backend: any SetupBackend, board: SetupBoard, refresh: @escaping Refresh,
         turnOn: @escaping TurnOn, changed: @escaping Changed, now: @escaping @Sendable () -> Date,
         sleep: @escaping @Sendable (TimeInterval) async -> Void, pollLimit: Int = 150,
         traceStore: SetupTraceStore = .shared) {
        self.tools = tools
        self.backend = backend
        self.board = board
        self.changed = changed
        self.sleep = sleep
        self.signIns = SignInWatcher(now: now, sleep: sleep)
        let runner = EngineSetupRunner(backend: backend, refreshUsage: refresh, turnOnProvider: turnOn, sleep: sleep, now: now, store: traceStore)
        for tool in tools {
            let flow = SetupFlow(tool: tool, runner: runner, pollLimit: pollLimit)
            flow.onChange = { state in
                board.set(tool.provider, state)
                changed()
            }
            flows[tool.provider] = flow
        }
    }

    func inspect(_ provider: ProviderID, enabled: Bool, fetchStatus: FetchStatus?) async {
        await flows[provider]?.inspect(enabled: enabled, fetchStatus: fetchStatus)
    }

    func setUp(_ provider: ProviderID) async {
        await flows[provider]?.setUp()
    }

    func tryAgain(_ provider: ProviderID) async {
        await flows[provider]?.tryAgain()
    }

    func turnOff(_ provider: ProviderID) async {
        await flows[provider]?.turnOff()
    }

    func isInstalled(_ provider: ProviderID) async -> Bool {
        guard let tool = tools.first(where: { $0.provider == provider }) else { return false }
        return await backend.locate(tool) != nil
    }

    func cancel(_ provider: ProviderID?) {
        for (id, flow) in flows where provider == nil || provider == id { flow.cancel() }
    }

    /// False when the CLI is missing or the console cannot open, so the caller offers setup instead.
    func signIn(_ provider: ProviderID, refresh: @escaping Refresh) async -> (opened: Bool, watch: Task<SignInResult, Never>?) {
        guard let tool = CLITool.forProvider(provider), tools.contains(tool) else { return (false, nil) }
        guard let executable = await backend.locate(tool) else {
            UsageLog.note("signin \(tool.rawValue) cli missing")
            return (false, nil)
        }
        guard let marker = await backend.openSignIn(tool, executable: executable) else {
            UsageLog.note("signin \(tool.rawValue) open failed")
            return (false, nil)
        }
        UsageLog.note("signin \(tool.rawValue) opened")
        let backend = self.backend
        let watch = signIns.watch(tool, isDone: { FileManager.default.fileExists(atPath: marker.path) },
                                  check: { await backend.checkLogin(tool, executable: executable) },
                                  onSignedIn: {
            try? FileManager.default.removeItem(at: marker)
            _ = await refresh(provider, true)
        })
        return (true, watch)
    }
}

@MainActor
private struct EngineSetupRunner: SetupRunner {
    let backend: any SetupBackend
    let refreshUsage: SetupCenter.Refresh
    let turnOnProvider: SetupCenter.TurnOn
    let sleep: @Sendable (TimeInterval) async -> Void
    let now: @Sendable () -> Date
    let store: SetupTraceStore

    func locate(_ tool: CLITool) async -> URL? { await backend.locate(tool) }

    func install(_ tool: CLITool) async -> ProcessOutput {
        let timeout = 300
        let attempted = backend.canInstall(tool)
        let startedAt = now()
        let output = await attempted ? backend.install(tool) : InstallText.output(exitCode: nil, started: false)
        let seconds = max(0, Int(now().timeIntervalSince(startedAt)))
        let version = await attempted ? backend.shellVersion() : nil
        store.recordInstall(tool, InstallRecord(
            method: "irm | iex", startedAt: startedAt, seconds: seconds, exitCode: output.exitCode,
            outcome: .from(exitCode: output.exitCode, output: output.output, seconds: seconds, timeout: timeout),
            shellVersion: version))
        return output
    }

    func turnOn(_ provider: ProviderID) async { await turnOnProvider(provider) }

    func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupRunningLogin)? {
        await backend.startLogin(tool, executable: executable).map(LoginHandle.init)
    }

    func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus {
        await backend.checkLogin(tool, executable: executable)
    }

    func sleepForStatusCheck() async {
        await sleep(2)
    }

    func refresh(_ provider: ProviderID, afterSignIn: Bool) async -> FetchStatus? {
        await refreshUsage(provider, afterSignIn)
    }
}

@MainActor
private final class LoginHandle: SetupRunningLogin {
    private let process: any SetupLoginProcess

    init(_ process: any SetupLoginProcess) { self.process = process }

    func terminate() { process.terminate() }
}
