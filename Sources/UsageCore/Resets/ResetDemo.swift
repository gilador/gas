import Foundation

/// Stands in for Codex and its CLI, so the whole flow can be seen without spending a reset. Only debug builds may use it.
public final class ResetDemo: @unchecked Sendable {
    private struct Client: ResetClient {
        let demo: ResetDemo
        let provider: ProviderID

        func details(expectedAccountTag: String, timeout: TimeInterval) async -> [ResetItem]? { nil }

        func consume(idempotencyKey: UUID, expectedAccountTag: String, timeout: TimeInterval) async -> ResetOutcome {
            try? await Task.sleep(nanoseconds: UInt64(demo.delay * 1_000_000_000))
            demo.spend(provider)
            return .reset
        }
    }

    public static func arrival(for provider: ProviderID) -> ResetArrival {
        ResetArrival(provider: provider, items: [])
    }

    private let lock = NSLock()
    private let expiry: Date
    private let delay: TimeInterval
    private var counts: [ProviderID: Int]

    public init(count: Int, now: Date = Date(), delay: TimeInterval = 2) {
        self.counts = count > 0 ? [.openai: count] : [:]
        self.expiry = now.addingTimeInterval(4 * 86_400)
        self.delay = delay
    }

    /// Any value of `GAS_DEBUG_RESETS` means the demo, so a typo never reaches the real CLI.
    public convenience init?(environment: [String: String], now: Date = Date()) {
        guard let value = environment["GAS_DEBUG_RESETS"] else { return nil }
        self.init(count: value == "0" ? 0 : value == "2" ? 2 : 1, now: now)
    }

    /// A center that saves nothing and knows no other client.
    public func makeCenter(clock: @escaping @Sendable () -> Date = { Date() }) -> ResetCenter {
        ResetCenter(store: ResetAttemptStore(fileURL: nil), clock: clock, providers: [.claude, .openai],
                    makeClient: { self.client(for: $0) })
    }

    public func add(to provider: ProviderID) {
        lock.withLock { counts[provider, default: 0] += 1 }
    }

    public func apply(to snapshot: UsageSnapshot) -> UsageSnapshot {
        let count = lock.withLock { counts[snapshot.provider] }
        // Codex's real resets stay hidden even with none made up: its button would talk to the stand-in.
        guard count != nil || snapshot.provider == .openai else { return snapshot }
        let resets = count.map { available in
            let items = (0..<available).map { ResetItem(kind: nil, expiresAt: expiry.addingTimeInterval(Double($0) * 7 * 86_400)) }
            return ResetSummary(available: available, items: items, accountTag: "demo")
        }
        return UsageSnapshot(provider: snapshot.provider, fetchedAt: snapshot.fetchedAt, limits: snapshot.limits,
                             status: snapshot.status, resets: resets)
    }

    func client(for provider: ProviderID) -> any ResetClient {
        Client(demo: self, provider: provider)
    }

    private func spend(_ provider: ProviderID) {
        lock.withLock {
            if let count = counts[provider] { counts[provider] = max(0, count - 1) }
        }
    }
}
