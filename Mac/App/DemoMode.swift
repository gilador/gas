import Foundation
import UsageCore

enum DemoMode {
    #if DEBUG
    static let run: DemoRun = {
        var environment = ProcessInfo.processInfo.environment
        // The app under test never starts with the real providers, whatever its environment.
        if Bundle.main.bundleIdentifier == "com.gilad.agentusage.e2e" { environment["GAS_DEBUG_DEMO"] = "1" }
        return DemoRun.resolve(environment: environment)
    }()

    static var isOn: Bool { run.isOn }

    static func resetDefaultsIfAsked() {
        guard ProcessInfo.processInfo.environment["GAS_DEBUG_RESET_DEFAULTS"] != nil,
              let bundleID = Bundle.main.bundleIdentifier, bundleID != "com.gilad.agentusage" else { return }
        UserDefaults.standard.removePersistentDomain(forName: bundleID)
    }
    #else
    static let isOn = false
    #endif
}

#if DEBUG
/// Every CLI is there and signed in, and nothing runs.
@MainActor
struct DemoSetupRunner: SetupRunner {
    let viewModel: UsageViewModel

    func locate(_ tool: CLITool) async -> URL? { URL(fileURLWithPath: "demo-\(tool.rawValue)") }
    func install(_ tool: CLITool) async -> ProcessOutput { ProcessOutput(exitCode: 0, output: "") }
    func turnOn(_ provider: ProviderID) async { ProviderSettings.setEnabled(true, for: provider) }
    func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupRunningLogin)? { nil }
    func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus { .loggedIn }
    func sleepForStatusCheck() async {}

    func refresh(_ provider: ProviderID, afterSignIn: Bool) async -> FetchStatus? {
        await viewModel.refreshAfterCurrent(asking: [provider], signedIn: afterSignIn ? [provider] : [])
        return viewModel.board.snapshot(for: provider)?.status
    }
}
#endif
