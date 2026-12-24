import Foundation

public struct ResetResult: Equatable, Sendable {
    public let text: String
    /// The provider's own page, offered when gas could not use the reset.
    public let pageURL: URL?

    public init(text: String, pageURL: URL?) {
        self.text = text
        self.pageURL = pageURL
    }
}

public struct ResetNotice: Equatable, Sendable {
    public let provider: ProviderID
    public let title: String
    public let body: String

    public init(provider: ProviderID, title: String, body: String) {
        self.provider = provider
        self.title = title
        self.body = body
    }
}

/// Every word about resets that the user sees, on both apps.
public enum ResetText {
    public static let use = "Use reset"
    public static let cancel = "Cancel"
    public static let checking = "Checking your limits…"
    public static let codexUsagePage = URL(string: "https://chatgpt.com/codex/settings/usage")!

    public static func product(_ provider: ProviderID) -> String {
        switch provider {
        case .claude: return "Claude"
        case .openai: return "Codex"
        case .xai: return "Grok"
        case .gemini: return "Gemini"
        }
    }

    public static func row(available: Int, firstExpiry: Date?, isNew: Bool, calendar: Calendar = .current) -> String? {
        guard let count = ResetCountText.text(for: available) else { return nil }
        let single = available == 1
        var text = (isNew ? "New: " : "") + "\(count) \(single ? "reset" : "resets") available"
        if let firstExpiry {
            text += " · \(single ? "use by" : "first expires") \(ResetTime.day(firstExpiry, calendar: calendar))"
        }
        return text
    }

    public static func badgeHelp(available: Int, clickable: Bool = false) -> String? {
        guard available > 0 else { return nil }
        let count = available == 1 ? "1 reset is available" : "More than 1 reset is available"
        return clickable ? "\(count). Click to use it." : count
    }

    public static func confirmationTitle(_ provider: ProviderID) -> String {
        "Use a \(product(provider)) reset?"
    }

    public static func confirmationDetail(_ provider: ProviderID) -> String {
        "It refills your \(product(provider)) limits now. This can't be undone."
    }

    public static func openPage(_ provider: ProviderID) -> String {
        "Open \(product(provider))"
    }

    public static func result(_ outcome: ResetOutcome, for provider: ProviderID, awaitingData: Bool = false) -> ResetResult {
        let name = product(provider)
        switch outcome {
        case .reset, .alreadyRedeemed:
            let wait = awaitingData ? " The numbers update in about a minute." : ""
            return ResetResult(text: "Your \(name) limits were reset." + wait, pageURL: nil)
        case .nothingToReset:
            return ResetResult(text: "Your \(name) limits don't need a reset right now. Your reset is kept.", pageURL: nil)
        case .noCredit:
            return ResetResult(text: "No reset is available any more.", pageURL: nil)
        case .unconfirmed:
            return ResetResult(text: "Couldn't confirm the reset. Checking your limits.", pageURL: nil)
        case .failed:
            return ResetResult(text: "Couldn't use the reset from gas.", pageURL: provider == .openai ? codexUsagePage : nil)
        }
    }

    public static func notice(_ arrival: ResetArrival, calendar: Calendar = .current) -> ResetNotice {
        let kind = arrival.kind.map { "\($0) " } ?? ""
        let date = arrival.expiresAt.map { " Use by \(ResetTime.day($0, calendar: calendar))." } ?? ""
        return ResetNotice(provider: arrival.provider,
                           title: "You just got a \(kind)reset on \(product(arrival.provider))",
                           body: "Use it from the gas menu when you run low." + date)
    }
}
