import Foundation

public struct AnalyticsCounters: Codable, Equatable {
    public var menuOpens = 0
    public var lowFuelWarnings = 0
    public var resetNotifications = 0
    public var resetsUsed = 0
    public var feedbackBugClicks = 0
    public var feedbackFeatureClicks = 0
    public var starClicks = 0
    public var signedOut: [ProviderID: Int] = [:]
    public var errors: [ProviderID: [String: Int]] = [:]

    static let errorCategories: Set<String> = [
        "unauthorized", "forbidden", "rate_limited", "client_error", "server_error", "other", "network", "keychain"
    ]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case menuOpens, lowFuelWarnings, resetNotifications, resetsUsed, feedbackBugClicks, feedbackFeatureClicks, starClicks
        case signedOutCounts, errors
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        menuOpens = try c.decodeIfPresent(Int.self, forKey: .menuOpens) ?? 0
        lowFuelWarnings = try c.decodeIfPresent(Int.self, forKey: .lowFuelWarnings) ?? 0
        resetNotifications = try c.decodeIfPresent(Int.self, forKey: .resetNotifications) ?? 0
        resetsUsed = try c.decodeIfPresent(Int.self, forKey: .resetsUsed) ?? 0
        feedbackBugClicks = try c.decodeIfPresent(Int.self, forKey: .feedbackBugClicks) ?? 0
        feedbackFeatureClicks = try c.decodeIfPresent(Int.self, forKey: .feedbackFeatureClicks) ?? 0
        starClicks = try c.decodeIfPresent(Int.self, forKey: .starClicks) ?? 0
        let out = try c.decodeIfPresent([String: Int].self, forKey: .signedOutCounts) ?? [:]
        signedOut = Dictionary(uniqueKeysWithValues: out.compactMap { key, count in
            ProviderID(rawValue: key).map { ($0, count) }
        })
        let errs = try c.decodeIfPresent([String: [String: Int]].self, forKey: .errors) ?? [:]
        errors = Dictionary(uniqueKeysWithValues: errs.compactMap { key, value in
            ProviderID(rawValue: key).map { ($0, value.filter { Self.errorCategories.contains($0.key) }) }
        })
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(menuOpens, forKey: .menuOpens)
        try c.encode(lowFuelWarnings, forKey: .lowFuelWarnings)
        try c.encode(resetNotifications, forKey: .resetNotifications)
        try c.encode(resetsUsed, forKey: .resetsUsed)
        try c.encode(feedbackBugClicks, forKey: .feedbackBugClicks)
        try c.encode(feedbackFeatureClicks, forKey: .feedbackFeatureClicks)
        try c.encode(starClicks, forKey: .starClicks)
        try c.encode(Dictionary(uniqueKeysWithValues: signedOut.map { ($0.key.rawValue, $0.value) }), forKey: .signedOutCounts)
        try c.encode(Dictionary(uniqueKeysWithValues: errors.map { ($0.key.rawValue, $0.value) }), forKey: .errors)
    }

    public var signedOutProviders: [ProviderID] {
        ProviderID.displayOrder.filter { (signedOut[$0] ?? 0) > 0 }
    }

    public mutating func record(_ updated: UsageBoard, since previous: UsageBoard) {
        for snapshot in updated.snapshots {
            let before = previous.snapshot(for: snapshot.provider)
            guard before?.fetchedAt != snapshot.fetchedAt || before?.status != snapshot.status
                || previous.lastRequest(for: snapshot.provider) != updated.lastRequest(for: snapshot.provider)
            else { continue }
            record(status: snapshot.status, failure: updated.failure(for: snapshot.provider), for: snapshot.provider)
        }
    }

    public mutating func record(status: FetchStatus, failure: FetchFailure?, for provider: ProviderID) {
        switch status {
        case .ok:
            return
        case .needsSignIn:
            signedOut[provider, default: 0] += 1
        case .keychainDenied:
            signedOut[provider, default: 0] += 1
            bump("keychain", provider)
        case .stale(_, let fix):
            if fix == .signIn { signedOut[provider, default: 0] += 1 }
            if failure == .network { bump("network", provider) }
        case .error:
            let category: String
            switch failure {
            case .http(let code): category = UsageLog.category(code)
            case .network: category = "network"
            case nil: category = "other"
            }
            bump(Self.errorCategories.contains(category) ? category : "other", provider)
        case .rateLimited:
            bump("rate_limited", provider)
        }
    }

    private mutating func bump(_ key: String, _ provider: ProviderID) {
        errors[provider, default: [:]][key, default: 0] += 1
    }

    public func subtracting(_ sent: AnalyticsCounters) -> AnalyticsCounters {
        var rest = self
        rest.menuOpens = max(0, menuOpens - sent.menuOpens)
        rest.lowFuelWarnings = max(0, lowFuelWarnings - sent.lowFuelWarnings)
        rest.resetNotifications = max(0, resetNotifications - sent.resetNotifications)
        rest.resetsUsed = max(0, resetsUsed - sent.resetsUsed)
        rest.feedbackBugClicks = max(0, feedbackBugClicks - sent.feedbackBugClicks)
        rest.feedbackFeatureClicks = max(0, feedbackFeatureClicks - sent.feedbackFeatureClicks)
        rest.starClicks = max(0, starClicks - sent.starClicks)
        rest.signedOut = signedOut.reduce(into: [:]) { left, entry in
            let remaining = entry.value - (sent.signedOut[entry.key] ?? 0)
            if remaining > 0 { left[entry.key] = remaining }
        }
        var errors: [ProviderID: [String: Int]] = [:]
        for (provider, counts) in self.errors {
            var left: [String: Int] = [:]
            for (category, count) in counts {
                let remaining = count - (sent.errors[provider]?[category] ?? 0)
                if remaining > 0 { left[category] = remaining }
            }
            if !left.isEmpty { errors[provider] = left }
        }
        rest.errors = errors
        return rest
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
