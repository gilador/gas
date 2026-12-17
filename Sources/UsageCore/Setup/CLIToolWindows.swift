#if os(Windows)
import Foundation

/// How a tool is installed on Windows: the vendor's official PowerShell one-liner, or by hand from its install page.
public enum WindowsInstaller: Equatable {
    case powerShell(URL)
    case page(URL)
}

extension CLITool {
    public var windowsInstaller: WindowsInstaller {
        switch self {
        case .claude: return .powerShell(URL(string: "https://claude.ai/install.ps1")!)
        case .codex: return .powerShell(URL(string: "https://chatgpt.com/codex/install.ps1")!)
        case .grok: return .powerShell(URL(string: "https://x.ai/cli/install.ps1")!)
        }
    }

    public var windowsInstallPage: URL {
        switch self {
        case .claude: return URL(string: "https://code.claude.com/docs/en/setup")!
        case .codex: return URL(string: "https://github.com/openai/codex")!
        case .grok: return URL(string: "https://x.ai/cli")!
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
    public static let windowsInstallAllowList: Set<String> = [
        "SYSTEMROOT", "WINDIR", "SYSTEMDRIVE", "COMSPEC", "PATHEXT", "PATH", "TEMP", "TMP",
        "USERPROFILE", "HOMEDRIVE", "HOMEPATH", "APPDATA", "LOCALAPPDATA", "PROGRAMDATA",
        "PROGRAMFILES", "PROGRAMFILES(X86)", "PROGRAMW6432",
        "COMMONPROGRAMFILES", "COMMONPROGRAMFILES(X86)", "COMMONPROGRAMW6432",
        "PUBLIC", "ALLUSERSPROFILE", "USERNAME", "USERDOMAIN", "COMPUTERNAME", "OS",
        "PROCESSOR_ARCHITECTURE", "PROCESSOR_ARCHITEW6432", "NUMBER_OF_PROCESSORS", "PSMODULEPATH"
    ]

    var windowsInstallLocations: Set<String> {
        switch self {
        case .claude: return ["CLAUDE_CONFIG_DIR"]
        case .codex: return ["CODEX_HOME"]
        case .grok: return ["GROK_HOME", "GROK_BIN_DIR"]
        }
    }

    /// The downloaded install script gets an allow-list environment only, so no API key or token reaches it.
    public func windowsInstallEnvironment(from environment: [String: String]) -> [String: String] {
        let allowed = Self.windowsInstallAllowList.union(windowsInstallLocations)
        var result = environment.filter { allowed.contains($0.key.uppercased()) }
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
        }
        return paths.compactMap { $0 }
    }

    public func locateOnWindows(environment: [String: String], isExecutable: (String) -> Bool,
                                whereLookup: (String) async -> String?) async -> URL? {
        if let path = windowsKnownPaths(environment: environment).first(where: isExecutable) {
            return URL(fileURLWithPath: path)
        }
        guard let output = await whereLookup(rawValue),
              let path = output.split(whereSeparator: \.isNewline)
                .map({ $0.trimmingCharacters(in: .whitespaces) })
                .first(where: { Self.isAbsoluteWindowsPath($0) && isExecutable($0) }) else { return nil }
        return URL(fileURLWithPath: path)
    }

    public func locateOnWindows() async -> URL? {
        let environment = ProcessInfo.processInfo.environment
        return await locateOnWindows(environment: environment, isExecutable: Self.isWindowsExecutable,
                                     whereLookup: { name in
            // `$PATH:` keeps where.exe out of the current folder.
            let output = await ProcessRunner.run(executable: Self.windowsWhere(environment: environment),
                                                 arguments: ["$PATH:\(name)"], timeout: 10, captureOutput: true)
            return output.exitCode == 0 ? output.output : nil
        })
    }

    public static func isWindowsExecutable(_ path: String) -> Bool {
        let lower = path.lowercased()
        guard lower.hasSuffix(".exe") || lower.hasSuffix(".cmd") else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    static func isAbsoluteWindowsPath(_ path: String) -> Bool {
        if path.hasPrefix("\\\\") { return true }
        let scalars = Array(path.unicodeScalars.prefix(3))
        guard scalars.count == 3, scalars[0].isASCII, CharacterSet.letters.contains(scalars[0]) else { return false }
        return scalars[1] == ":" && (scalars[2] == "\\" || scalars[2] == "/")
    }
}
#endif
