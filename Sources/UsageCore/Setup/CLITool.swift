import Foundation

public enum LoginStatus: Equatable {
    case loggedIn
    case loggedOut
    case unknown
}

public enum LoginCheck: Equatable {
    case command([String])
    case grokSignIn
}

public enum CLITool: String, CaseIterable {
    case claude
    case codex
    case grok

    public var provider: ProviderID {
        switch self {
        case .claude: return .claude
        case .codex: return .openai
        case .grok: return .xai
        }
    }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex CLI"
        case .grok: return "Grok CLI"
        }
    }

    public var installerURL: URL {
        switch self {
        case .claude: return URL(string: "https://claude.ai/install.sh")!
        case .codex: return URL(string: "https://chatgpt.com/codex/install.sh")!
        case .grok: return URL(string: "https://x.ai/cli/install.sh")!
        }
    }

    public var installerShell: String { self == .codex ? "/bin/sh" : "/bin/bash" }

    public var loginArguments: [String] {
        self == .claude ? ["auth", "login", "--claudeai"] : ["login"]
    }

    public var loginCheck: LoginCheck {
        switch self {
        case .claude: return .command(["auth", "status"])
        case .codex: return .command(["login", "status"])
        case .grok: return .grokSignIn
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
        }
    }

    public func locateTrace(home: String, isExecutable: (String) -> Bool,
                            shellLookup: (String) async -> String?) async -> LookupTrace {
        await CLILookup.run(known: knownPaths(home: home),
                            check: { path in
            guard path.hasPrefix("/") else { return .skipped("not a full path") }
            return isExecutable(path) ? .usable : .missing
        },
                            pathLookup: {
            await shellLookup(rawValue).map { $0.split(whereSeparator: \.isNewline).map(String.init) }
        })
    }

    public func locate(home: String, isExecutable: (String) -> Bool,
                       shellLookup: (String) async -> String?) async -> URL? {
        await locateTrace(home: home, isExecutable: isExecutable, shellLookup: shellLookup)
            .used.map { URL(fileURLWithPath: $0) }
    }

    public func locate() async -> URL? {
        let trace = await locateTrace(home: FileManager.default.homeDirectoryForCurrentUser.path,
                                      isExecutable: { FileManager.default.isExecutableFile(atPath: $0) },
                                      shellLookup: { name in
            let output = await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/zsh"),
                                                 arguments: ["-lc", "command -v \(name)"], timeout: 10,
                                                 captureOutput: true)
            return output.exitCode == 0 ? output.output : nil
        })
        SetupTraceStore.shared.recordLookup(self, trace)
        return trace.used.map { URL(fileURLWithPath: $0) }
    }

    public static func windowsCheck(_ path: String,
                                    fileExists: (String) -> (exists: Bool, isDirectory: Bool)) -> LookupCheck {
        guard isAbsoluteWindowsPath(path) else { return .skipped("not a full path") }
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
        case .grok:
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
}
