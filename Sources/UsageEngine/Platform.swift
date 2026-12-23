import Foundation
import UsageCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum EnginePlatform: String, Sendable {
    case windows, macos, other

    public static var current: EnginePlatform {
        #if os(Windows)
        return .windows
        #elseif os(macOS)
        return .macos
        #else
        return .other
        #endif
    }

    public var systemName: String {
        switch self {
        case .windows: return "Windows"
        case .macos: return "macOS"
        case .other: return "OS"
        }
    }

    public var providers: [ProviderID] { ProviderID.displayOrder }
}

public struct EngineOptions: Equatable, Sendable {
    public var stateDirectory: URL
    public var appVersion: String
    public var demo: Bool

    public static let defaultAppVersion = "dev"

    public static func parse(arguments: [String], environment: [String: String],
                             platform: EnginePlatform = .current) -> EngineOptions {
        var stateDir: String?
        var version: String?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            let next = index + 1 < arguments.count ? arguments[index + 1] : nil
            switch argument {
            case "--state-dir": stateDir = next; index += 1
            case "--app-version": version = next; index += 1
            default: break
            }
            index += 1
        }
        let directory = stateDir.flatMap { $0.isEmpty ? nil : $0 }
            ?? environment["GAS_STATE_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        return EngineOptions(stateDirectory: directory.map { URL(fileURLWithPath: $0, isDirectory: true) }
                                ?? defaultStateDirectory(environment: environment, platform: platform),
                             appVersion: version.flatMap { $0.isEmpty ? nil : $0 } ?? defaultAppVersion,
                             demo: environment["GAS_DEBUG_DEMO"].map { !$0.isEmpty } ?? false)
    }

    static func defaultStateDirectory(environment: [String: String], platform: EnginePlatform) -> URL {
        if platform == .windows, let local = environment["LOCALAPPDATA"], !local.isEmpty {
            return URL(fileURLWithPath: local, isDirectory: true).appendingPathComponent("gas", isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("gas-engine", isDirectory: true)
    }
}

public struct ServiceEndpoints: Equatable, Sendable {
    public static let production = ServiceEndpoints(claude: URL(string: "https://api.anthropic.com")!,
                                                    openAI: URL(string: "https://chatgpt.com")!)

    public var claude: URL
    public var openAI: URL

    #if DEBUG
    public static let isDebugBuild = true
    #else
    public static let isDebugBuild = false
    #endif

    /// The bearer token goes to these hosts, so a release build never takes them from the environment.
    public static func resolve(environment: [String: String], isDebug: Bool = isDebugBuild) -> ServiceEndpoints {
        guard isDebug else { return production }
        return ServiceEndpoints(claude: developmentOverride(environment["ANTHROPIC_BASE_URL"]) ?? production.claude,
                                openAI: developmentOverride(environment["CHATGPT_BASE_URL"]) ?? production.openAI)
    }

    static func developmentOverride(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        switch scheme {
        case "https": return url
        case "http": return host == "127.0.0.1" || host == "localhost" ? url : nil
        default: return nil
        }
    }
}

public enum ProviderFactory {
    /// The real providers for this system, in display order, without the ones it does not offer.
    public static func live(environment: [String: String], platform: EnginePlatform = .current,
                            claudeRenewer: TokenRenewer? = nil) -> [any UsageProvider] {
        let endpoints = ServiceEndpoints.resolve(environment: environment)
        #if canImport(Security)
        let tokenReader: TokenReader = SecurityCLITokenReader()
        #else
        let tokenReader: TokenReader = FileClaudeTokenReader()
        #endif
        let registry = ProviderRegistry.makeDefault(tokenReader: tokenReader,
                                                    codexAuthReader: FileCodexAuthReader(),
                                                    grokAuthReader: FileGrokAuthReader(),
                                                    httpClient: URLSessionHTTPClient(),
                                                    claudeBaseURL: endpoints.claude,
                                                    openAIBaseURL: endpoints.openAI,
                                                    claudeRenewer: claudeRenewer)
        return available(registry.providers, platform: platform)
    }

    public static func available(_ providers: [any UsageProvider], platform: EnginePlatform) -> [any UsageProvider] {
        providers.filter { platform.providers.contains($0.id) }
    }

    /// Where each provider's sign-in lives, for diagnostics; only whether the file exists is reported.
    public static func credentialFiles(environment: [String: String], platform: EnginePlatform,
                                       home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [CredentialFileSummary] {
        let files: [(ProviderID, String, URL)] = [
            (.claude, ProviderID.claude.clientName, FileClaudeTokenReader.defaultURL(environment: environment)),
            (.openai, ProviderID.openai.clientName, FileCodexAuthReader.defaultURL(environment: environment)),
            (.xai, ProviderID.xai.clientName, FileGrokAuthReader.defaultURL(environment: environment)),
            (.gemini, "Antigravity (agy)", FileGeminiAuthReader.defaultAntigravityURL(environment: environment)),
            (.gemini, ProviderID.gemini.clientName, FileGeminiAuthReader.defaultURL(environment: environment))
        ].filter { platform.providers.contains($0.0) }
        return files.map { _, client, url in
            CredentialFileSummary(client: client, path: displayPath(url.path, home: home, platform: platform),
                                  exists: FileManager.default.fileExists(atPath: url.path))
        }
    }

    static func displayPath(_ path: String, home: String, platform: EnginePlatform) -> String {
        guard platform != .windows else { return DiagnosticsPath.windows(path, home: home) }
        guard !home.isEmpty, path.hasPrefix(home) else { return path }
        return "~" + path.dropFirst(home.count)
    }
}
