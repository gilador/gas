import AppKit
import Combine
import UsageCore

@MainActor
final class SetupModel: ObservableObject {
    @Published private(set) var rows: [ProviderID: SetupState] = [:]

    private let viewModel: UsageViewModel
    private let geminiAuthReader = FileGeminiAuthReader()
    private var flows: [ProviderID: SetupFlow] = [:]
    private var tasks: [ProviderID: Task<Void, Never>] = [:]
    private let signIns = SignInWatcher()

    init(viewModel: UsageViewModel) {
        self.viewModel = viewModel
        let runner = makeRunner()
        for tool in CLITool.allCases {
            let flow = SetupFlow(tool: tool, runner: runner)
            flow.onChange = { [weak self] state in self?.rows[tool.provider] = state }
            flows[tool.provider] = flow
        }
    }

    private func makeRunner() -> AppSetupRunner {
        AppSetupRunner(viewModel: viewModel, geminiAuthReader: geminiAuthReader)
    }

    var needsAttention: Bool {
        ProviderID.displayOrder.contains { provider in
            ProviderSettings.isEnabled(provider) && rows[provider]?.needsUserAction == true
        }
    }

    func inspect() async {
        for provider in ProviderID.displayOrder {
            await flows[provider]?.inspect(enabled: ProviderSettings.isEnabled(provider),
                                           fetchStatus: viewModel.board.snapshot(for: provider)?.status)
        }
    }

    func setUp(_ provider: ProviderID) {
        guard tasks[provider] == nil else { return }
        if provider == .gemini { geminiAuthReader.resetKeychainDenial() }
        tasks[provider] = Task {
            await flows[provider]?.setUp()
            if !Task.isCancelled { tasks[provider] = nil }
        }
    }

    func tryAgain(_ provider: ProviderID) {
        guard tasks[provider] == nil else { return }
        if provider == .gemini { geminiAuthReader.resetKeychainDenial() }
        tasks[provider] = Task {
            await flows[provider]?.tryAgain()
            if !Task.isCancelled { tasks[provider] = nil }
        }
    }

    func dontUse(_ provider: ProviderID) {
        flows[provider]?.turnOff()
        tasks[provider]?.cancel()
        tasks[provider] = nil
        ProviderSettings.setEnabled(false, for: provider)
    }

    func use(_ provider: ProviderID) {
        ProviderSettings.setEnabled(true, for: provider)
        Task {
            await viewModel.refresh(manual: true)
            await flows[provider]?.inspect(enabled: true,
                                           fetchStatus: viewModel.board.snapshot(for: provider)?.status)
        }
    }

    func cancel() {
        // Only running flows: closing the window must not turn idle rows into "Setup stopped".
        for provider in tasks.keys { flows[provider]?.cancel() }
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }

    func signIn(_ provider: ProviderID, orSetUp setUp: @escaping () -> Void) {
        guard let tool = CLITool.allCases.first(where: { $0.provider == provider }) else { return }
        if provider == .gemini { geminiAuthReader.resetKeychainDenial() }
        let runner = makeRunner()
        Task {
            guard let executable = await runner.locate(tool) else {
                UsageLog.note("signin \(tool.rawValue) cli missing")
                setUp()
                return
            }
            guard await SignInTerminal.open(tool, executable: executable) else {
                UsageLog.note("signin \(tool.rawValue) open failed")
                setUp()
                return
            }
            UsageLog.note("signin \(tool.rawValue) opened")
            let marker = SignInTerminal.marker(for: tool)
            signIns.watch(tool, isDone: { FileManager.default.fileExists(atPath: marker.path) },
                          check: { await runner.checkLogin(tool, executable: executable) },
                          onSignedIn: {
                try? FileManager.default.removeItem(at: marker)
                _ = await runner.refresh(provider)
            })
        }
    }
}

@MainActor
private final class AppLoginProcess: SetupRunningLogin {
    private let process: Process

    init(_ process: Process) { self.process = process }

    func terminate() {
        if process.isRunning { process.terminate() }
    }
}

@MainActor
private final class TerminalLoginHandle: SetupRunningLogin {
    func terminate() {}
}

@MainActor
private struct AppSetupRunner: SetupRunner {
    let viewModel: UsageViewModel
    let geminiAuthReader: FileGeminiAuthReader

    func locate(_ tool: CLITool) async -> URL? { await tool.locate() }

    func install(_ tool: CLITool) async -> ProcessOutput {
        let command = "set -o pipefail; /usr/bin/curl -fsSL \(tool.installerURL.absoluteString) | \(tool.installerShell)"
        let startedAt = Date()
        let output = await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/zsh"),
                                             arguments: ["-c", command], timeout: 300, captureOutput: true)
        let seconds = max(0, Int(Date().timeIntervalSince(startedAt)))
        SetupTraceStore.shared.recordInstall(tool, InstallRecord(
            method: "curl | \(tool.installerShell == "/bin/sh" ? "sh" : "bash")", startedAt: startedAt, seconds: seconds,
            exitCode: output.exitCode,
            outcome: .from(exitCode: output.exitCode, output: output.output, seconds: seconds, timeout: 300,
                           cancelled: Task.isCancelled),
            shellVersion: nil))
        return output
    }

    func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupRunningLogin)? {
        if tool == .gemini {
            guard await SignInTerminal.open(tool, executable: executable) else { return nil }
            return TerminalLoginHandle()
        }
        return ProcessRunner.start(executable: executable, arguments: tool.loginArguments).map(AppLoginProcess.init)
    }

    func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus {
        switch tool.loginCheck {
        case .grokSignIn:
            return await Task.detached { CLITool.grokLoginStatus(reader: FileGrokAuthReader()) }.value
        case .geminiSignIn:
            let reader = geminiAuthReader
            return await Task.detached { CLITool.geminiLoginStatus(reader: reader) }.value
        case .command(let arguments):
            let result = await ProcessRunner.run(executable: executable, arguments: arguments,
                                                 timeout: 10, captureOutput: true)
            return tool.parseLoginStatus(output: result.output, exitCode: result.exitCode)
        }
    }

    func sleepForStatusCheck() async {
        try? await Task.sleep(for: .seconds(2))
    }

    func refresh(_ provider: ProviderID) async -> FetchStatus? {
        await viewModel.refresh(manual: true)
        return viewModel.board.snapshot(for: provider)?.status
    }
}
