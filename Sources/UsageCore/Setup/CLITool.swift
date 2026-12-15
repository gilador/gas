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
        case .gemini: return "Gemini CLI"
        }
    }

    public var installerURL: URL? {
        switch self {
        case .claude: return URL(string: "https://claude.ai/install.sh")!
        case .codex: return URL(string: "https://chatgpt.com/codex/install.sh")!
        case .grok: return URL(string: "https://x.ai/cli/install.sh")!
        case .gemini: return nil
        }
    }

    public var installerShell: String { self == .codex ? "/bin/sh" : "/bin/bash" }

    public var installCommand: String {
        if let installerURL {
            return "set -o pipefail; /usr/bin/curl -fsSL \(installerURL.absoluteString) | \(installerShell)"
        }
        return "export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"; if command -v brew >/dev/null 2>&1; then brew install gemini-cli; elif command -v npm >/dev/null 2>&1; then npm install -g @google/gemini-cli; else echo 'Install Homebrew or Node.js first' >&2; exit 1; fi"
    }

    public var loginArguments: [String] {
        switch self {
        case .claude: return ["auth", "login", "--claudeai"]
        case .codex, .grok: return ["login"]
        case .gemini: return []
        }
    }

    public func loginArguments(for executable: String) -> [String] {
        if self == .gemini {
            let name = URL(fileURLWithPath: executable).lastPathComponent
            if name == "agy" || name == "antigravity" {
                return ["login"]
            }
        }
        return loginArguments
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

    private var executableNames: [String] {
        self == .gemini ? ["agy", "gemini"] : [rawValue]
    }

    public func locate(home: String, isExecutable: (String) -> Bool,
                       shellLookup: (String) async -> String?) async -> URL? {
        if let path = knownPaths(home: home).first(where: isExecutable) {
            return URL(fileURLWithPath: path)
        }
        for name in executableNames {
            if let output = await shellLookup(name),
               let path = output.split(whereSeparator: \.isNewline).map(String.init)
                .first(where: { $0.hasPrefix("/") && isExecutable($0) }) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    public func locate() async -> URL? {
        await locate(home: FileManager.default.homeDirectoryForCurrentUser.path,
                     isExecutable: { FileManager.default.isExecutableFile(atPath: $0) },
                     shellLookup: { name in
            let output = await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/zsh"),
                                                 arguments: ["-lc", "export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"; command -v \(name)"],
                                                 timeout: 10,
                                                 captureOutput: true)
            return output.exitCode == 0 ? output.output : nil
        })
    }

    public func parseLoginStatus(output: String, exitCode: Int32?) -> LoginStatus {
        switch self {
        case .claude:
            guard exitCode == 0,
                  let data = output.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let loggedIn = json["loggedIn"] as? Bool else { return .unknown }
            return loggedIn ? .loggedIn : .loggedOut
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
