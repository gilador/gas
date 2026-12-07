import Foundation

public struct AnalyticsCounters: Codable, Equatable {
    public var menuOpens = 0
    public var lowFuelWarnings = 0
    public var feedbackBugClicks = 0
    public var feedbackFeatureClicks = 0
    public var starClicks = 0
    public var signedOut: Set<ProviderID> = []
    public var errors: [ProviderID: [String: Int]] = [:]

    static let errorCategories: Set<String> = [
        "unauthorized", "forbidden", "rate_limited", "client_error", "server_error", "other", "network", "keychain"
    ]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case menuOpens, lowFuelWarnings, feedbackBugClicks, feedbackFeatureClicks, starClicks, signedOut, errors
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        menuOpens = try c.decodeIfPresent(Int.self, forKey: .menuOpens) ?? 0
        lowFuelWarnings = try c.decodeIfPresent(Int.self, forKey: .lowFuelWarnings) ?? 0
        feedbackBugClicks = try c.decodeIfPresent(Int.self, forKey: .feedbackBugClicks) ?? 0
        feedbackFeatureClicks = try c.decodeIfPresent(Int.self, forKey: .feedbackFeatureClicks) ?? 0
        starClicks = try c.decodeIfPresent(Int.self, forKey: .starClicks) ?? 0
        let out = try c.decodeIfPresent([String].self, forKey: .signedOut) ?? []
        signedOut = Set(out.compactMap(ProviderID.init(rawValue:)))
        let errs = try c.decodeIfPresent([String: [String: Int]].self, forKey: .errors) ?? [:]
        errors = Dictionary(uniqueKeysWithValues: errs.compactMap { key, value in
            ProviderID(rawValue: key).map { ($0, value.filter { Self.errorCategories.contains($0.key) }) }
        })
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(menuOpens, forKey: .menuOpens)
        try c.encode(lowFuelWarnings, forKey: .lowFuelWarnings)
        try c.encode(feedbackBugClicks, forKey: .feedbackBugClicks)
        try c.encode(feedbackFeatureClicks, forKey: .feedbackFeatureClicks)
        try c.encode(starClicks, forKey: .starClicks)
        try c.encode(signedOut.map(\.rawValue).sorted(), forKey: .signedOut)
        try c.encode(Dictionary(uniqueKeysWithValues: errors.map { ($0.key.rawValue, $0.value) }), forKey: .errors)
    }

    public mutating func record(status: FetchStatus, httpStatus: Int?, for provider: ProviderID) {
        switch status {
        case .ok:
            return
        case .needsSignIn:
            signedOut.insert(provider)
        case .keychainDenied:
            signedOut.insert(provider)
            bump("keychain", provider)
        case .stale(_, let fix):
            if fix == .signIn { signedOut.insert(provider) }
        case .error:
            let category = httpStatus.map(UsageLog.category) ?? "network"
            bump(Self.errorCategories.contains(category) ? category : "other", provider)
        case .rateLimited:
            bump("rate_limited", provider)
        }
    }

    private mutating func bump(_ key: String, _ provider: ProviderID) {
        errors[provider, default: [:]][key, default: 0] += 1
    }

    public static func decode(_ data: Data?) -> AnalyticsCounters {
        guard let data, let value = try? JSONDecoder().decode(AnalyticsCounters.self, from: data) else {
            return AnalyticsCounters()
        }
        return value
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data()
    }
}
