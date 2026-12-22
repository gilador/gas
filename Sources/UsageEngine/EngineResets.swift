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
            center = demo.makeCenter(clock: clock)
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
