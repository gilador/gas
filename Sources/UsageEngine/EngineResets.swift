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
        return ResetServices(attemptsFile: attemptsFile, makeClient: { provider in
            guard provider == .openai else { return nil }
            return await codexClient(environment: environment, appVersion: appVersion, backend: backend)
        })
        #else
        return ResetServices(attemptsFile: attemptsFile, makeClient: { _ in nil })
        #endif
    }

    #if os(Windows)
    static func codexClient(environment: [String: String], appVersion: String, backend: any SetupBackend) async -> CodexResetClient? {
        guard let executable = await backend.locate(.codex) else { return nil }
        let channel = WindowsLineChannel(executable: executable, arguments: ["app-server"], environment: cliEnvironment(from: environment))
        return CodexResetClient(channel: channel, now: { Date() }, appVersion: appVersion)
    }
    #endif

    static func cliEnvironment(from environment: [String: String]) -> [String: String] {
        var kept = WindowsEnvironment.keeping(cliNames, from: environment)
        // cmd.exe would otherwise run a `node` from the working folder before the one on PATH.
        kept["NoDefaultCurrentDirectoryInExePath"] = "1"
        return kept
    }
}

/// What the UI is told about one provider's resets; `offer` names the one attempt the button is for.
public struct OfferedResets: Equatable, Sendable {
    public let state: ResetState
    /// Present exactly when the button is ready.
    public let offer: String?

    public init(_ state: ResetState, offer: String) {
        self.state = state
        self.offer = state.button == .ready ? offer : nil
    }
}

/// One random value per provider, good for one attempt and only while the account and its count stay the same.
private final class ResetOffers: @unchecked Sendable {
    private struct Issued {
        let accountTag: String?
        let available: Int?
        let offer: String
    }

    private let lock = NSLock()
    private var issued: [ProviderID: Issued] = [:]

    func offer(for snapshot: UsageSnapshot) -> String {
        lock.lock(); defer { lock.unlock() }
        return current(snapshot)
    }

    /// True for one caller only, also when the same offer comes twice at once.
    func take(_ offer: String, for snapshot: UsageSnapshot) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard current(snapshot) == offer else { return false }
        issued[snapshot.provider] = nil
        return true
    }

    private func current(_ snapshot: UsageSnapshot) -> String {
        let resets = snapshot.resets
        if let last = issued[snapshot.provider], last.accountTag == resets?.accountTag, last.available == resets?.available {
            return last.offer
        }
        let offer = UUID().uuidString
        issued[snapshot.provider] = Issued(accountTag: resets?.accountTag, available: resets?.available, offer: offer)
        return offer
    }
}

/// Connects `ResetCenter` to the engine's snapshots and messages.
final class EngineResets: Sendable {
    let center: ResetCenter
    let demo: ResetDemo?
    private let offers = ResetOffers()

    init(_ services: ResetServices, clock: @escaping @Sendable () -> Date, writer: FileWriter) {
        demo = services.demo
        if let demo = services.demo {
            center = demo.makeCenter(clock: clock)
        } else {
            let store = ResetAttemptStore(fileURL: services.attemptsFile, write: { data, url in
                guard writer.write(data, to: url) else { throw CocoaError(.fileWriteUnknown) }
            })
            center = ResetCenter(store: store, clock: clock, makeClient: services.makeClient)
        }
    }

    /// Nil for a provider with nothing to show about resets.
    func state(for snapshot: UsageSnapshot) -> OfferedResets? {
        let snapshot = shown(snapshot)
        let state = center.state(for: snapshot)
        // Asked for also when nothing is shown, so that a count of 0 ends the offer before it.
        let offer = offers.offer(for: snapshot)
        return state.countText == nil && state.result == nil ? nil : OfferedResets(state, offer: offer)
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

    /// True when the usage data has to be read again. Another offer than the current one does nothing, and an attempt uses up its offer.
    func use(_ snapshot: UsageSnapshot, offer: String) async -> Bool {
        let snapshot = shown(snapshot)
        guard center.state(for: snapshot).button == .ready, offers.take(offer, for: snapshot) else { return false }
        return await center.use(snapshot)?.needsRefresh ?? false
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
