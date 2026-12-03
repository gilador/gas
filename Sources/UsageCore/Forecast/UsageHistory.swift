import Foundation

public struct UsageHistory: Codable, Sendable, Equatable {
    public static let retention: TimeInterval = 60 * 60
    public static let rateLimitPause: TimeInterval = 6 * 60 * 60
    /// Samples further ahead than this mean the clock moved back.
    static let futureTolerance: TimeInterval = 5 * 60

    private var samples: [UsageSample]
    private var pausedUntil: [String: Date]

    public init() {
        self.samples = []
        self.pausedUntil = [:]
    }

    public mutating func record(_ snapshot: UsageSnapshot, now: Date) {
        prune(now: now)
        switch snapshot.status {
        case .ok:
            for limit in snapshot.limits { add(limit, from: snapshot) }
        case .rateLimited(let until, let wait):
            // fetchedAt may be the last good reading, so the 429 time comes from the wait.
            let pauseEnd = until.addingTimeInterval(-wait + Self.rateLimitPause)
            let key = snapshot.provider.rawValue
            pausedUntil[key] = max(pausedUntil[key] ?? pauseEnd, pauseEnd)
        default:
            break
        }
    }

    public func samples(for provider: ProviderID, limitID: String) -> [UsageSample] {
        samples.filter { $0.provider == provider && $0.limitID == limitID }.sorted { $0.at < $1.at }
    }

    public func isFastSamplingPaused(_ provider: ProviderID, now: Date) -> Bool {
        guard let until = pausedUntil[provider.rawValue] else { return false }
        return now < until
    }

    private mutating func add(_ limit: UsageLimit, from snapshot: UsageSnapshot) {
        let provider = snapshot.provider
        if let newest = samples(for: provider, limitID: limit.id).last {
            guard snapshot.fetchedAt > newest.at else { return }
            let window = limit.resetsAt?.timeIntervalSince1970 ?? 0
            let newWindow = !ThresholdEvaluator.isSameWindow(newest.resetsAt?.timeIntervalSince1970 ?? 0, window)
            if newWindow || limit.percentUsed < newest.percentUsed {
                samples.removeAll { $0.provider == provider && $0.limitID == limit.id }
            }
        }
        samples.append(UsageSample(provider: provider, limitID: limit.id, percentUsed: limit.percentUsed,
                                   resetsAt: limit.resetsAt, at: snapshot.fetchedAt))
    }

    private mutating func prune(now: Date) {
        let oldest = now.addingTimeInterval(-Self.retention)
        let latest = now.addingTimeInterval(Self.futureTolerance)
        samples.removeAll { $0.at < oldest || $0.at > latest }
        pausedUntil = pausedUntil.filter { $0.value > now }
    }
}
