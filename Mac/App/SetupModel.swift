import AppKit
import Combine
import UsageCore

@MainActor
final class SetupModel: ObservableObject {
    @Published private(set) var rows: [ProviderID: SetupState] = [:]

    private let viewModel: UsageViewModel
    private var flows: [ProviderID: SetupFlow] = [:]
    private let signIns = SignInWatcher()

    init(viewModel: UsageViewModel) {
        self.viewModel = viewModel
        for tool in CLITool.allCases {
            let flow = SetupFlow(tool: tool, runner: AppSetupRunner(viewModel: viewModel))
            flow.onChange = { [weak self] state in self?.rows[tool.provider] = state }
            flows[tool.provider] = flow
        }
    }

    var needsAttention: Bool {
        ProviderID.displayOrder.contains { provider in
            ProviderSettings.isEnabled(provider) && rows[provider]?.needsUserAction == true
        }
    }

    func inspect(_ providers: [ProviderID] = ProviderID.displayOrder) async {
        for provider in providers {
            await flows[provider]?.inspect(enabled: ProviderSettings.isEnabled(provider),
                                           fetchStatus: viewModel.board.snapshot(for: provider)?.status)
        }
    }

    /// Gives the provider flags the user has not chosen the state of the Mac.
    func followInstalled() async {
        let chosen = ProviderSettings.chosen()
        guard chosen.count < ProviderID.displayOrder.count else { return }
        let working = ProviderID.displayOrder.filter { ProviderSeed.works(viewModel.board.snapshot(for: $0)?.status) }
        let unknown = ProviderID.displayOrder.filter { chosen[$0] == nil && !working.contains($0) }
        let installed = await ProviderSeed.installed(among: unknown) { provider in
            await CLITool.allCases.first { $0.provider == provider }?.locate() != nil
        }.union(working)
        let before = ProviderSettings.enabled()
        // Read again: the user can choose during the lookups.
        let flags = ProviderSeed.flags(providers: ProviderID.displayOrder, chosen: ProviderSettings.chosen(), installed: installed)
        for (provider, enabled) in flags { ProviderSettings.setAutomatic(enabled, for: provider) }
        let enabled = ProviderSettings.enabled()
        let changed = ProviderID.displayOrder.filter { before.contains($0) != enabled.contains($0) }
        guard !changed.isEmpty else { return }
        UsageLog.note("providers follow the installed tools: \(enabled.map(\.rawValue).joined(separator: " "))")
        if changed.contains(where: enabled.contains) { await viewModel.refreshAfterCurrent() }
        await inspect(changed)
    }

    func setUp(_ provider: ProviderID) {
        Task {
            await flows[provider]?.setUp()
            await setupEnded(provider)
        }
    }

    func tryAgain(_ provider: ProviderID) {
        Task {
            await flows[provider]?.tryAgain()
            await setupEnded(provider)
        }
    }

    private func setupEnded(_ provider: ProviderID) async {
        if rows[provider] == .ready { await followInstalled() }
    }

    func dontUse(_ provider: ProviderID) {
        guard ProviderSettings.canTurnOff(provider) else { return }
        ProviderSettings.setEnabled(false, for: provider)
        turnedOff(provider)
    }

    func turnedOff(_ provider: ProviderID) {
        Task { await flows[provider]?.turnOff() }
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
        for flow in flows.values { flow.cancel() }
    }

    func signIn(_ provider: ProviderID, orSetUp setUp: @escaping () -> Void) {
        guard let tool = CLITool.allCases.first(where: { $0.provider == provider }) else { return }
        let runner = AppSetupRunner(viewModel: viewModel)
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
private struct AppSetupRunner: SetupRunner {
    let viewModel: UsageViewModel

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
            outcome: .from(exitCode: output.exitCode, output: output.output, seconds: seconds, timeout: 300),
            shellVersion: nil))
        return output
    }

    func turnOn(_ provider: ProviderID) async { ProviderSettings.setEnabled(true, for: provider) }

    func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupRunningLogin)? {
        ProcessRunner.start(executable: executable, arguments: tool.loginArguments).map(AppLoginProcess.init)
    }

    func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus {
        switch tool.loginCheck {
        case .grokSignIn:
            return await Task.detached { CLITool.grokLoginStatus(reader: FileGrokAuthReader()) }.value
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
        await viewModel.refreshAfterCurrent()
        return viewModel.board.snapshot(for: provider)?.status
    }
}
