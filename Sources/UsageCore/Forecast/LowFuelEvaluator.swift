import Foundation

public struct LowFuelWarning: Equatable, Sendable {
    public let provider: ProviderID
    public let limit: UsageLimit
    public let emptyAt: Date

    public init(provider: ProviderID, limit: UsageLimit, emptyAt: Date) {
        self.provider = provider
        self.limit = limit
        self.emptyAt = emptyAt
    }
}

/// One warning per provider-wide limit per reset window, when it runs out within 30 minutes.
public enum LowFuelEvaluator {
    public static func evaluate(_ snapshot: UsageSnapshot, history: UsageHistory,
                                state: inout NotificationState, now: Date) -> [LowFuelWarning] {
        let forecasts = UsageForecast.forecasts(for: snapshot, history: history, now: now)
        var warnings: [LowFuelWarning] = []
        for limit in snapshot.limits where !limit.id.hasPrefix("weekly_scoped") {
            guard let emptyAt = forecasts[limit.id], UsageForecast.isLowFuel(emptyAt, now: now) else { continue }
            let key = "\(snapshot.provider.rawValue)#\(limit.id)#lowfuel"
            let window = limit.resetsAt?.timeIntervalSince1970 ?? 0
            guard !ThresholdEvaluator.isSameWindow(state.fired[key], window) else { continue }
            warnings.append(LowFuelWarning(provider: snapshot.provider, limit: limit, emptyAt: emptyAt))
            state.fired[key] = window
        }
        return warnings
    }
}
