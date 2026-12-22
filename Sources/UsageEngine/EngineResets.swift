import Foundation
import UsageCore

/// What the engine needs to use resets: where the pending attempts are kept, and how to reach a provider's CLI.
public struct ResetServices: Sendable {
    static let cliNames = WindowsEnvironment.installerNames.union(["CODEX_HOME", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY"])

    public var attemptsFile: URL?
    /// Nil when the provider's CLI is not installed.
    public var makeClient: @Sendable (ProviderID) async -> (any ResetClient)?
    public var demo: ResetDemo?

    public init(attemptsFile: URL?, makeClient: @escaping @Sendable (ProviderID) async -> (any ResetClient)?,
                demo: ResetDemo? = nil) {
        self.attemptsFile = attemptsFile
        self.makeClient = makeClient
        self.demo = demo
    }

    /// Shows a count but never starts a CLI.
    public static var disabled: ResetServices { ResetServices(attemptsFile: nil, makeClient: { _ in nil }) }

    public static func live(attemptsFile: URL, environment: [String: String], appVersion: String,
                            backend: any SetupBackend) -> ResetServices {
        #if os(Windows)
        let variables = cliEnvironment(from: environment)
        return ResetServices(attemptsFile: attemptsFile, makeClient: { provider in
            guard provider == .openai, let executable = await backend.locate(.codex) else { return nil }
            let channel = WindowsLineChannel(executable: executable, arguments: ["app-server"], environment: variables)
            return CodexResetClient(channel: channel, now: { Date() }, appVersion: appVersion)
        })
        #else
        return ResetServices(attemptsFile: attemptsFile, makeClient: { _ in nil })
        #endif
    }

    /// Where the CLI finds its sign-in and the network, and nothing else that can hold a secret.
    static func cliEnvironment(from environment: [String: String]) -> [String: String] {
        WindowsEnvironment.keeping(cliNames, from: environment)
    }
}

/// Connects `ResetCenter` to the engine's snapshots and messages.
final class EngineResets: Sendable {
    let center: ResetCenter
    let demo: ResetDemo?

    init(_ services: ResetServices, clock: @escaping @Sendable () -> Date) {
        demo = services.demo
        if let demo = services.demo {
            center = ResetCenter(store: ResetAttemptStore(fileURL: nil), clock: clock, makeClient: { _ in demo })
        } else {
            center = ResetCenter(store: ResetAttemptStore(fileURL: services.attemptsFile), clock: clock,
                                 makeClient: services.makeClient)
        }
    }

    /// Nil for a provider with nothing to show about resets.
    func state(for snapshot: UsageSnapshot) -> ResetState? {
        let state = center.state(for: shown(snapshot))
        return state.countText == nil && state.result == nil ? nil : state
    }

    /// Call for each snapshot a refresh fetched, also while the user wants no notification, so that the saved count advances.
    func received(_ snapshot: UsageSnapshot, alertState: inout NotificationState) -> ResetArrival? {
        let snapshot = shown(snapshot)
        center.received(snapshot)
        // A demo count must not become the saved count of a real account.
        return demo == nil ? ResetArrivalEvaluator.evaluate(snapshot, state: &alertState) : nil
    }

    func announce(_ arrival: ResetArrival, in snapshot: UsageSnapshot) async -> NotifyMessage? {
        await center.announce(arrival, in: shown(snapshot)).map(NotificationTexts.message)
    }

    func readDetails(for snapshot: UsageSnapshot) async {
        await center.readDetails(for: shown(snapshot))
    }

    /// True when the usage data has to be read again.
    func use(_ snapshot: UsageSnapshot) async -> Bool {
        await center.use(shown(snapshot))?.needsRefresh ?? false
    }

    /// The board keeps the provider's own kind names; only known ones may reach the UI. The center needs the account tag.
    private func shown(_ snapshot: UsageSnapshot) -> UsageSnapshot {
        let snapshot = demo?.apply(to: snapshot) ?? snapshot
        guard let resets = snapshot.resets else { return snapshot }
        return UsageSnapshot(provider: snapshot.provider, fetchedAt: snapshot.fetchedAt, limits: snapshot.limits, status: snapshot.status,
                             resets: ResetSummary(available: resets.available, items: Sanitizer.resets(resets).items,
                                                  accountTag: resets.accountTag))
    }
}

/// Stands in for Codex and its CLI, so the whole flow can be seen without spending a reset.
public final class ResetDemo: ResetClient, @unchecked Sendable {
    private let lock = NSLock()
    private let expiry: Date
    private let busy: TimeInterval
    private var count: Int

    init(count: Int, now: Date, busy: TimeInterval = 2) {
        self.count = count
        self.expiry = now.addingTimeInterval(4 * 86_400)
        self.busy = busy
    }

    /// Any value means the demo, so a typo never reaches the real CLI.
    public static func debug(environment: [String: String], isDebug: Bool = ServiceEndpoints.isDebugBuild) -> ResetDemo? {
        guard isDebug, let value = environment["GAS_DEBUG_RESETS"] else { return nil }
        return ResetDemo(count: value == "2" ? 2 : 1, now: Date())
    }

    var available: Int { lock.withLock { count } }

    func apply(to snapshot: UsageSnapshot) -> UsageSnapshot {
        guard snapshot.provider == .openai else { return snapshot }
        let available = self.available
        let items = (0..<available).map { ResetItem(kind: nil, expiresAt: expiry.addingTimeInterval(Double($0) * 7 * 86_400)) }
        return UsageSnapshot(provider: snapshot.provider, fetchedAt: snapshot.fetchedAt, limits: snapshot.limits, status: snapshot.status,
                             resets: ResetSummary(available: available, items: items, accountTag: "demo"))
    }

    public func details(expectedAccountTag: String, timeout: TimeInterval) async -> [ResetItem]? { nil }

    public func consume(idempotencyKey: UUID, expectedAccountTag: String, timeout: TimeInterval) async -> ResetOutcome {
        try? await Task.sleep(nanoseconds: UInt64(busy * 1_000_000_000))
        lock.withLock { count = max(0, count - 1) }
        return .reset
    }
}
