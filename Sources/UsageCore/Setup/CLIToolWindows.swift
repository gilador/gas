#if os(Windows)
import Foundation

/// How a tool is installed on Windows: the vendor's official PowerShell one-liner, npm when it is there, or by hand from its install page.
public enum WindowsInstaller: Equatable {
    case powerShell(URL)
    case npm
    case page(URL)
}

extension CLITool {
    public var windowsInstaller: WindowsInstaller {
        switch self {
        case .claude: return .powerShell(URL(string: "https://claude.ai/install.ps1")!)
        case .codex: return .powerShell(URL(string: "https://chatgpt.com/codex/install.ps1")!)
        case .grok: return .powerShell(URL(string: "https://x.ai/cli/install.ps1")!)
        case .gemini: return .npm
        }
    }

    public var windowsInstallPage: URL {
        switch self {
        case .claude: return URL(string: "https://code.claude.com/docs/en/setup")!
        case .codex: return URL(string: "https://github.com/openai/codex")!
        case .grok: return URL(string: "https://x.ai/cli")!
        case .gemini: return URL(string: "https://github.com/google-gemini/gemini-cli")!
        }
    }

    /// The vendor's documented command, run by Windows PowerShell; nil when the tool has no script installer.
    public var windowsInstallCommand: String? {
        guard case .powerShell(let url) = windowsInstaller else { return nil }
        return "irm \(url.absoluteString) | iex"
    }

    public func windowsInstallArguments() -> [String]? {
        windowsInstallCommand.map { ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", $0] }
    }

    /// Codex's installer asks questions unless told not to; the answers default to no.
    public var windowsInstallEnvironment: [String: String] {
        self == .codex ? ["CODEX_NON_INTERACTIVE": "1"] : [:]
    }

    /// What Windows PowerShell and a download need, plus where each tool keeps its files; nothing that can hold a secret.
    public static let windowsInstallAllowList: Set<String> =
        WindowsEnvironment.installerNames

    var windowsInstallLocations: Set<String> {
        switch self {
        case .claude: return ["CLAUDE_CONFIG_DIR"]
        case .codex: return ["CODEX_HOME"]
        case .grok: return ["GROK_HOME", "GROK_BIN_DIR"]
        case .gemini: return []
        }
    }

    /// The downloaded install script gets an allow-list environment only, so no API key or token reaches it.
    public func windowsInstallEnvironment(from environment: [String: String]) -> [String: String] {
        let allowed = Self.windowsInstallAllowList.union(windowsInstallLocations)
        var result = WindowsEnvironment.keeping(allowed, from: environment)
        for (name, value) in windowsInstallEnvironment {
            result = result.filter { $0.key.uppercased() != name.uppercased() }
            result[name] = value
        }
        return result
    }

    public static func windowsPowerShell(environment: [String: String]) -> URL {
        URL(fileURLWithPath: systemRoot(environment) + "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
    }

    public static func windowsWhere(environment: [String: String]) -> URL {
        URL(fileURLWithPath: systemRoot(environment) + "\\System32\\where.exe")
    }

    private static func systemRoot(_ environment: [String: String]) -> String {
        let root = environment["SystemRoot"] ?? environment["SYSTEMROOT"] ?? ""
        return root.isEmpty ? "C:\\Windows" : root
    }

    func windowsKnownPaths(environment: [String: String]) -> [String] {
        let profile = environment["USERPROFILE"].flatMap { $0.isEmpty ? nil : $0 }
        let roaming = environment["APPDATA"].flatMap { $0.isEmpty ? nil : $0 }
        let local = environment["LOCALAPPDATA"].flatMap { $0.isEmpty ? nil : $0 }
        var paths: [String?]
        switch self {
        case .claude:
            paths = [profile.map { "\($0)\\.local\\bin\\claude.exe" },
                     local.map { "\($0)\\Microsoft\\WinGet\\Links\\claude.exe" },
                     roaming.map { "\($0)\\npm\\claude.cmd" }]
        case .codex:
            paths = [local.map { "\($0)\\Programs\\OpenAI\\Codex\\bin\\codex.exe" },
                     profile.map { "\($0)\\.local\\bin\\codex.exe" },
                     roaming.map { "\($0)\\npm\\codex.cmd" }]
        case .grok:
            let custom = environment["GROK_BIN_DIR"].flatMap { Self.isAbsoluteWindowsPath($0) ? $0 : nil }
            paths = [custom.map { "\($0.hasSuffix("\\") ? String($0.dropLast()) : $0)\\grok.exe" },
                     profile.map { "\($0)\\.grok\\bin\\grok.exe" }]
        case .gemini:
            paths = [roaming.map { "\($0)\\npm\\gemini.cmd" }]
        }
        return paths.compactMap { $0 }
    }

    public func locateOnWindows(environment: [String: String], isExecutable: (String) -> Bool,
                                whereLookup: (String) async -> String?) async -> URL? {
        if let path = windowsKnownPaths(environment: environment).first(where: isExecutable) {
            return URL(fileURLWithPath: path)
        }
        for name in executableNames {
            if let output = await whereLookup(name),
               let path = output.split(whereSeparator: \.isNewline)
                .map({ $0.trimmingCharacters(in: .whitespaces) })
                .first(where: { Self.isAbsoluteWindowsPath($0) && isExecutable($0) }) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    public func locateOnWindows() async -> URL? {
        let environment = ProcessInfo.processInfo.environment
        return await locateOnWindows(environment: environment, isExecutable: Self.isWindowsExecutable,
                                     whereLookup: Self.windowsWhereLookup(environment: environment))
    }

    static func windowsWhereLookup(environment: [String: String]) -> (String) async -> String? {
        { name in
            // `$PATH:` keeps where.exe out of the current folder.
            let output = await ProcessRunner.run(executable: Self.windowsWhere(environment: environment),
                                                 arguments: ["$PATH:\(name)"], timeout: 10, captureOutput: true)
            return output.exitCode == 0 ? output.output : nil
        }
    }

    public static func isWindowsExecutable(_ path: String) -> Bool {
        let lower = path.lowercased()
        guard lower.hasSuffix(".exe") || lower.hasSuffix(".cmd") else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}

extension GeminiWindowsInstall {
    public static func locateNpm() async -> URL? {
        let environment = ProcessInfo.processInfo.environment
        return await locateNpm(environment: environment, isExecutable: CLITool.isWindowsExecutable,
                               whereLookup: CLITool.windowsWhereLookup(environment: environment))
            .map { URL(fileURLWithPath: $0) }
    }
}
#endif
