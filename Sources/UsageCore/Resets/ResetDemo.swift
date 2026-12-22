import Foundation

/// Stands in for Codex and its CLI, so the whole flow can be seen without spending a reset. Only debug builds may use it.
public final class ResetDemo: ResetClient, @unchecked Sendable {
    /// The demo's reset, announced once at start.
    public static let arrival = ResetArrival(provider: .openai, items: [])

    private let lock = NSLock()
    private let expiry: Date
    private let delay: TimeInterval
    private var count: Int

    public init(count: Int, now: Date = Date(), delay: TimeInterval = 2) {
        self.count = count
        self.expiry = now.addingTimeInterval(4 * 86_400)
        self.delay = delay
    }

    /// Any value of `GAS_DEBUG_RESETS` means the demo, so a typo never reaches the real CLI.
    public convenience init?(environment: [String: String], now: Date = Date()) {
        guard let value = environment["GAS_DEBUG_RESETS"] else { return nil }
        self.init(count: value == "2" ? 2 : 1, now: now)
    }

    /// A center that saves nothing and knows no other client.
    public func makeCenter(clock: @escaping @Sendable () -> Date = { Date() }) -> ResetCenter {
        ResetCenter(store: ResetAttemptStore(fileURL: nil), clock: clock, makeClient: { _ in self })
    }

    public func apply(to snapshot: UsageSnapshot) -> UsageSnapshot {
        guard snapshot.provider == .openai else { return snapshot }
        let available = lock.withLock { count }
        let items = (0..<available).map { ResetItem(kind: nil, expiresAt: expiry.addingTimeInterval(Double($0) * 7 * 86_400)) }
        return UsageSnapshot(provider: snapshot.provider, fetchedAt: snapshot.fetchedAt, limits: snapshot.limits,
                             status: snapshot.status,
                             resets: ResetSummary(available: available, items: items, accountTag: "demo"))
    }

    public func details(expectedAccountTag: String, timeout: TimeInterval) async -> [ResetItem]? { nil }

    public func consume(idempotencyKey: UUID, expectedAccountTag: String, timeout: TimeInterval) async -> ResetOutcome {
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        lock.withLock { count = max(0, count - 1) }
        return .reset
    }
}
