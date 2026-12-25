import Foundation
import UsageCore

/// Canned providers for UI work and screenshots (`GAS_DEBUG_DEMO`): no network, no sign-in files.
public struct DemoProvider: UsageProvider {
    public let id: ProviderID
    private let limits: [(id: String, label: String, percent: Double, resetsIn: TimeInterval)]
    private let clock: @Sendable () -> Date

    public var minimumInterval: TimeInterval { 0 }
    public var manualMinimumInterval: TimeInterval { 0 }

    init(id: ProviderID, limits: [(id: String, label: String, percent: Double, resetsIn: TimeInterval)],
         clock: @escaping @Sendable () -> Date) {
        self.id = id
        self.limits = limits
        self.clock = clock
    }

    public static func all(platform: EnginePlatform = .current,
                           clock: @escaping @Sendable () -> Date = { Date() }) -> [any UsageProvider] {
        let providers: [DemoProvider] = [
            DemoProvider(id: .claude, limits: [("session", "Session (5h)", 72, 2 * 3600 + 10 * 60),
                                               ("weekly_all", "Weekly", 41, 4 * 86_400 + 5 * 3600)], clock: clock),
            DemoProvider(id: .openai, limits: [("session", "Session (5h)", 91, 47 * 60),
                                               ("weekly_all", "Weekly", 88, 2 * 86_400 + 3 * 3600)], clock: clock),
            DemoProvider(id: .xai, limits: [("monthly", "Monthly (Grok CLI)", 23, 12 * 86_400)], clock: clock),
            DemoProvider(id: .gemini, limits: [("session", "Session (5h)", 18, 3 * 3600 + 20 * 60),
                                               ("weekly_all", "Weekly", 52, 3 * 86_400 + 2 * 3600)], clock: clock)
        ]
        return providers.filter { platform.providers.contains($0.id) }
    }

    public func fetch() async throws -> FetchOutcome {
        let now = clock()
        // Fixed demo thresholds, so screenshots show the warning and critical colors.
        let built = limits.map { limit in
            UsageLimit(id: limit.id, label: limit.label, percentUsed: limit.percent,
                       resetsAt: now.addingTimeInterval(limit.resetsIn),
                       severity: Severity.from(percent: limit.percent, warning: 65, critical: 85))
        }
        return FetchOutcome(snapshot: UsageSnapshot(provider: id, fetchedAt: now, limits: built, status: .ok),
                            requestSent: false)
    }
}
