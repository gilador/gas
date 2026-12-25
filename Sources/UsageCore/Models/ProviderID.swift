public enum ProviderID: String, Codable, Sendable, CaseIterable {
    case claude
    case xai
    case openai
    case gemini

    public static let displayOrder: [ProviderID] = [.claude, .openai, .xai, .gemini]

    public var isEnabledByDefault: Bool { self == .claude || self == .openai }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .openai: return "OpenAI"
        case .xai: return "xAI"
        case .gemini: return "Gemini"
        }
    }

    public var glyph: String {
        switch self {
        case .claude: return "◐"
        case .openai: return "⬡"
        case .xai: return "✕"
        case .gemini: return "✦"
        }
    }

    public var signInHint: String {
        switch self {
        case .claude: return "Run /login in Claude Code"
        case .openai: return "Run codex login in Terminal"
        case .xai: return "Run grok login in Terminal"
        case .gemini: return "Run agy login (or gemini) in Terminal"
        }
    }

    public var clientName: String {
        switch self {
        case .claude: return "Claude Code"
        case .openai: return "Codex CLI"
        case .xai: return "Grok CLI"
        case .gemini: return "Antigravity CLI"
        }
    }
}
