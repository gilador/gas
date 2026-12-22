import AppKit
import Combine
import UsageCore

/// Connects `ResetCenter` to the app: the Codex CLI, the confirmation and the refresh after an attempt.
@MainActor
final class ResetActions: ObservableObject {
    weak var viewModel: UsageViewModel?
    private let center: ResetCenter

    init(containerURL: URL) {
        #if DEBUG
        if let demo = ResetDemo.current {
            center = ResetCenter(store: ResetAttemptStore(fileURL: nil), makeClient: { _ in demo })
        } else {
            center = Self.codexCenter(containerURL)
        }
        #else
        center = Self.codexCenter(containerURL)
        #endif
        center.onChange = { [weak self] in
            Task { @MainActor in self?.objectWillChange.send() }
        }
    }

    static var isDemo: Bool {
        #if DEBUG
        return ResetDemo.current != nil
        #else
        return false
        #endif
    }

    func shown(_ snapshot: UsageSnapshot) -> UsageSnapshot {
        #if DEBUG
        return ResetDemo.current?.apply(to: snapshot) ?? snapshot
        #else
        return snapshot
        #endif
    }

    func state(for snapshot: UsageSnapshot) -> ResetState { center.state(for: snapshot) }

    func menuOpened() { center.menuOpened() }

    func received(_ fresh: [UsageSnapshot], arrivals: [ResetArrival]) {
        for snapshot in fresh.map(shown) {
            center.received(snapshot)
            let arrival = ResetSettings.tellsAboutNew() ? arrivals.first { $0.provider == snapshot.provider } : nil
            Task {
                guard let arrival else { return await center.readDetails(for: snapshot) }
                guard let notice = await center.announce(arrival, in: snapshot) else { return }
                AnalyticsService.shared.recordResetNotification()
                viewModel?.notifications.post(notice)
            }
        }
    }

    func use(_ provider: ProviderID) {
        // Read again after the confirmation, which can stay open while the data gets old.
        guard confirms(provider),
              let snapshot = viewModel?.visibleSnapshots.first(where: { $0.provider == provider }) else { return }
        Task {
            guard let use = await center.use(snapshot) else { return }
            if use.outcome.usedReset && !Self.isDemo { AnalyticsService.shared.recordResetUsed() }
            if use.needsRefresh { await viewModel?.refreshAfterReset(provider) }
        }
    }

    private func confirms(_ provider: ProviderID) -> Bool {
        let alert = NSAlert()
        alert.messageText = ResetText.confirmationTitle(provider)
        alert.informativeText = ResetText.confirmationDetail(provider)
        // No Return key: a reset can't be taken back.
        alert.addButton(withTitle: ResetText.use).keyEquivalent = ""
        alert.addButton(withTitle: ResetText.cancel).keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func codexCenter(_ containerURL: URL) -> ResetCenter {
        ResetCenter(store: ResetAttemptStore(fileURL: containerURL.appendingPathComponent("reset-attempts.json")),
                    makeClient: codexClient)
    }

    @Sendable
    private nonisolated static func codexClient(_ provider: ProviderID) async -> (any ResetClient)? {
        guard provider == .openai, let executable = await CLITool.codex.locate() else { return nil }
        let channel = ProcessLineChannel(executable: executable, arguments: ["app-server"],
                                         environment: CLIEnvironment.forExecutable(
                                             executable, resolved: executable.resolvingSymlinksInPath(),
                                             from: ProcessInfo.processInfo.environment))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        return CodexResetClient(channel: channel, now: { Date() }, appVersion: version)
    }

    #if DEBUG
    func announceDemo() {
        guard Self.isDemo, let snapshot = viewModel?.visibleSnapshots.first(where: { $0.provider == .openai }) else { return }
        Task { _ = await center.announce(ResetArrival(provider: .openai, items: []), in: snapshot) }
    }
    #endif
}

#if DEBUG
/// Stands in for Codex and its CLI, so the whole flow can be seen without spending a reset.
private final class ResetDemo: ResetClient, @unchecked Sendable {
    // Any value means the demo, so a typo never reaches the real CLI.
    static let current = ProcessInfo.processInfo.environment["GAS_DEBUG_RESETS"].map { ResetDemo(count: $0 == "2" ? 2 : 1) }

    private let lock = NSLock()
    private let expiry = Date().addingTimeInterval(4 * 86400)
    private var count: Int

    private init(count: Int) { self.count = count }

    func apply(to snapshot: UsageSnapshot) -> UsageSnapshot {
        guard snapshot.provider == .openai else { return snapshot }
        let available = lock.withLock { count }
        let items = (0..<available).map { ResetItem(kind: nil, expiresAt: expiry.addingTimeInterval(Double($0) * 7 * 86400)) }
        return UsageSnapshot(provider: snapshot.provider, fetchedAt: snapshot.fetchedAt, limits: snapshot.limits,
                             status: snapshot.status,
                             resets: ResetSummary(available: available, items: items, accountTag: "demo"))
    }

    func details(expectedAccountTag: String, timeout: TimeInterval) async -> [ResetItem]? { nil }

    func consume(idempotencyKey: UUID, expectedAccountTag: String, timeout: TimeInterval) async -> ResetOutcome {
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        lock.withLock { count = max(0, count - 1) }
        return .reset
    }
}
#endif
