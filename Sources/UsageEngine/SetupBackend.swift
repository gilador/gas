import Foundation
import UsageCore

public protocol SetupLoginProcess: Sendable {
    func terminate()
}

/// What setup needs from the system: finding, installing and signing in to the CLIs. Tests use a stub.
public protocol SetupBackend: Sendable {
    func locate(_ tool: CLITool) async -> URL?
    func canInstall(_ tool: CLITool) -> Bool
    func installPage(_ tool: CLITool) -> URL?
    /// The output is a fixed gas text, never the installer's own output.
    func install(_ tool: CLITool) async -> ProcessOutput
    func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupLoginProcess)?
    func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus
    /// Opens a visible console that signs in; the marker file appears when the sign-in succeeded. Nil when it cannot open.
    func openSignIn(_ tool: CLITool, executable: URL) async -> URL?
}

public enum InstallText {
    public static let failed = "the installer stopped with an error"
    public static let timedOut = "the installer took too long"
    public static let notStarted = "the installer could not start"
    public static let all: Set<String> = [failed, timedOut, notStarted]

    public static func output(exitCode: Int32?, started: Bool) -> ProcessOutput {
        guard started else { return ProcessOutput(exitCode: nil, output: notStarted) }
        guard let exitCode else { return ProcessOutput(exitCode: nil, output: timedOut) }
        return ProcessOutput(exitCode: exitCode, output: exitCode == 0 ? "" : failed)
    }
}

/// Demo mode: every CLI is there and signed in, and nothing runs.
public struct DemoSetupBackend: SetupBackend {
    public init() {}
    public func locate(_ tool: CLITool) async -> URL? { URL(fileURLWithPath: "demo-\(tool.rawValue)") }
    public func canInstall(_ tool: CLITool) -> Bool { true }
    public func installPage(_ tool: CLITool) -> URL? { nil }
    public func install(_ tool: CLITool) async -> ProcessOutput { ProcessOutput(exitCode: 0, output: "") }
    public func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupLoginProcess)? { nil }
    public func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus { .loggedIn }
    public func openSignIn(_ tool: CLITool, executable: URL) async -> URL? { nil }
}

/// Systems without a setup backend: no CLI is found, so setup offers nothing it cannot do.
public struct UnsupportedSetupBackend: SetupBackend {
    public init() {}
    public func locate(_ tool: CLITool) async -> URL? { nil }
    public func canInstall(_ tool: CLITool) -> Bool { false }
    public func installPage(_ tool: CLITool) -> URL? { nil }
    public func install(_ tool: CLITool) async -> ProcessOutput { InstallText.output(exitCode: nil, started: false) }
    public func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupLoginProcess)? { nil }
    public func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus { .unknown }
    public func openSignIn(_ tool: CLITool, executable: URL) async -> URL? { nil }
}

extension CLITool {
    public static func forProvider(_ provider: ProviderID) -> CLITool? {
        allCases.first { $0.provider == provider }
    }
}
