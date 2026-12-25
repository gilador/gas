import Foundation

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
