import Foundation

public enum LoginStatus: Equatable {
    case loggedIn
    case loggedOut
    case unknown
}

public enum LoginCheck: Equatable {
    case command([String])
    case grokSignIn
    case geminiSignIn
}

public enum CLITool: String, CaseIterable {
    case claude
    case codex
    case grok
    case gemini

    public var provider: ProviderID {
        switch self {
        case .claude: return .claude
        case .codex: return .openai
        case .grok: return .xai
        case .gemini: return .gemini
        }
    }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex CLI"
        case .grok: return "Grok CLI"
        case .gemini: return "Antigravity CLI"
        }
    }

    /// Gemini CLI still works when it is there, but gas installs its successor, Antigravity CLI.
    public func displayName(for executable: String) -> String {
        self == .gemini && !Self.isAntigravity(executable) ? "Gemini CLI" : displayName
    }

    public var installerURL: URL {
        switch self {
        case .claude: return URL(string: "https://claude.ai/install.sh")!
        case .codex: return URL(string: "https://chatgpt.com/codex/install.sh")!
        case .grok: return URL(string: "https://x.ai/cli/install.sh")!
        case .gemini: return URL(string: "https://antigravity.google/cli/install.sh")!
        }
    }

    public var installerShell: String { self == .codex ? "/bin/sh" : "/bin/bash" }

    public var loginArguments: [String] {
        switch self {
        case .claude: return ["auth", "login", "--claudeai"]
        case .codex, .grok: return ["login"]
        case .gemini: return []
        }
    }

    public func loginArguments(for executable: String) -> [String] {
        if self == .gemini, Self.isAntigravity(executable) {
            return ["login"]
        }
        return loginArguments
    }

    /// agy is `agy` on the Mac and `agy.exe` or `agy.cmd` on Windows.
    public static func isAntigravity(_ executable: String) -> Bool {
        let names = ["agy", "antigravity"]
        let name = executable.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let lower = name.lowercased()
        if lower.hasSuffix(".exe") || lower.hasSuffix(".cmd") { return names.contains(String(lower.dropLast(4))) }
        return names.contains(name)
    }

    public var loginCheck: LoginCheck {
        switch self {
        case .claude: return .command(["auth", "status"])
        case .codex: return .command(["login", "status"])
        case .grok: return .grokSignIn
        case .gemini: return .geminiSignIn
        }
    }

    private func knownPaths(home: String) -> [String] {
        switch self {
        case .claude:
            return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                    "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        case .codex:
            return ["\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        case .grok:
            return ["\(home)/.grok/bin/grok"]
        case .gemini:
            return ["/opt/homebrew/bin/agy", "/usr/local/bin/agy",
                    "\(home)/.local/bin/agy", "\(home)/.antigravity/antigravity/bin/agy",
                    "\(home)/.antigravity/bin/agy", "\(home)/.agy/bin/agy",
                    "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
                    "/opt/homebrew/bin/gemini", "/usr/local/bin/gemini",
                    "\(home)/.npm-global/bin/gemini", "\(home)/.local/bin/gemini",
                    "\(home)/.volta/bin/gemini", "\(home)/.bun/bin/gemini"]
        }
    }

    var executableNames: [String] {
        self == .gemini ? ["agy", "gemini"] : [rawValue]
    }

    public func locateTrace(home: String, isExecutable: (String) -> Bool,
                            shellLookup: (String) async -> ProcessOutput) async -> LookupTrace {
        await CLILookup.run(known: knownPaths(home: home),
                            check: { Self.macCheck($0, isExecutable: isExecutable) },
                            names: executableNames, pathLookup: { PathLookup.from(await shellLookup($0)) })
    }

    static func macCheck(_ path: String, isExecutable: (String) -> Bool) -> LookupCheck {
        guard path.hasPrefix("/") else { return .notAPath }
        return isExecutable(path) ? .usable : .missing
    }

    public func locate(home: String, isExecutable: (String) -> Bool,
                       shellLookup: (String) async -> ProcessOutput) async -> URL? {
        await locateTrace(home: home, isExecutable: isExecutable, shellLookup: shellLookup)
            .used.map { URL(fileURLWithPath: $0) }
    }

    public func locate() async -> URL? {
        let trace = await locateTrace(home: FileManager.default.homeDirectoryForCurrentUser.path,
                                      isExecutable: { FileManager.default.isExecutableFile(atPath: $0) },
                                      shellLookup: Self.loginShellLookup)
        SetupTraceStore.shared.recordLookup(self, trace)
        return trace.used.map { URL(fileURLWithPath: $0) }
    }

    static func loginShellLookup(_ name: String) async -> ProcessOutput {
        await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/zsh"),
                                arguments: ["-lc", "command -v \(name)"], timeout: 10, captureOutput: true)
    }

    public static func windowsCheck(_ path: String,
                                    fileExists: (String) -> (exists: Bool, isDirectory: Bool)) -> LookupCheck {
        guard isAbsoluteWindowsPath(path) else { return .notAPath }
        let lower = path.lowercased()
        guard lower.hasSuffix(".exe") || lower.hasSuffix(".cmd") else { return .skipped("not .exe or .cmd") }
        let found = fileExists(path)
        guard found.exists else { return .missing }
        return found.isDirectory ? .skipped("a folder") : .usable
    }

    static func isAbsoluteWindowsPath(_ path: String) -> Bool {
        if path.hasPrefix("\\\\") { return true }
        let scalars = Array(path.unicodeScalars.prefix(3))
        guard scalars.count == 3, scalars[0].isASCII, CharacterSet.letters.contains(scalars[0]) else { return false }
        return scalars[1] == ":" && (scalars[2] == "\\" || scalars[2] == "/")
    }

    public func parseLoginStatus(output: String, exitCode: Int32?) -> LoginStatus {
        switch self {
        case .claude:
            guard let data = output.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let loggedIn = json["loggedIn"] as? Bool else { return .unknown }
            // Newer Claude Code exits 1 when it reports a logged-out account.
            switch (loggedIn, exitCode) {
            case (true, 0): return .loggedIn
            case (false, 0), (false, 1): return .loggedOut
            default: return .unknown
            }
        case .codex:
            switch exitCode {
            case 0: return .loggedIn
            case 1: return .loggedOut
            default: return .unknown
            }
        case .grok, .gemini:
            return .unknown
        }
    }

    /// Grok's login status is read from its sign-in file, so setup never runs grok to ask.
    public static func grokLoginStatus(reader: GrokAuthReader, now: Date = Date()) -> LoginStatus {
        do {
            return try reader.readGrokAuth().expiresAt > now ? .loggedIn : .loggedOut
        } catch GrokAuthError.notFound {
            return .loggedOut
        } catch {
            return .unknown
        }
    }

    /// Gemini's login status is read from its sign-in store, so setup never runs gemini to ask.
    public static func geminiLoginStatus(reader: GeminiAuthReader, now: Date = Date()) -> LoginStatus {
        do {
            let auth = try reader.readGeminiAuth()
            guard let expiresAt = auth.expiresAt else { return .loggedIn }
            return expiresAt > now ? .loggedIn : .loggedOut
        } catch GeminiAuthError.notFound {
            return .loggedOut
        } catch {
            return .unknown
        }
    }
}
