import Foundation

public struct ResetArrival: Equatable, Sendable {
    public let provider: ProviderID
    public let kind: String?
    public let expiresAt: Date?

    public init(provider: ProviderID, kind: String?, expiresAt: Date?) {
        self.provider = provider
        self.kind = kind
        self.expiresAt = expiresAt
    }

    /// Described by the reset that expires last, which is the newest one.
    public init(provider: ProviderID, items: [ResetItem]) {
        let dated = items.filter { $0.expiresAt != nil }
        let newest = dated.max { $0.expiresAt! < $1.expiresAt! } ?? items.first
        self.init(provider: provider, kind: newest?.kind, expiresAt: newest?.expiresAt)
    }
}

/// One arrival each time an account's reset count goes up; the first count seen is silent.
public enum ResetArrivalEvaluator {
    public static func evaluate(_ snapshot: UsageSnapshot, state: inout NotificationState) -> ResetArrival? {
        guard let resets = snapshot.resets else { return nil }
        let key = "\(snapshot.provider.rawValue)#resets" + (resets.accountTag.map { "#\($0)" } ?? "")
        let count = Double(resets.available)
        let seen = state.fired.updateValue(count, forKey: key)
        guard let seen, count > seen else { return nil }
        return ResetArrival(provider: snapshot.provider, items: resets.items)
    }
}
