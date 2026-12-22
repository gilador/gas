import AppKit
import Combine
import UsageCore

/// Connects `ResetCenter` to the app: the Codex CLI, the confirmation and the refresh after an attempt.
@MainActor
final class ResetActions: ObservableObject {
    weak var viewModel: UsageViewModel?
    var onNewReset: ((ResetNotice) -> Void)?
    private let center: ResetCenter
    #if DEBUG
    private static let demo = ResetDemo(environment: ProcessInfo.processInfo.environment)
    #endif

    init(containerURL: URL) {
        #if DEBUG
        if let demo = Self.demo {
            center = demo.makeCenter()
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
        return demo != nil
        #else
        return false
        #endif
    }

    func shown(_ snapshot: UsageSnapshot) -> UsageSnapshot {
        #if DEBUG
        return Self.demo?.apply(to: snapshot) ?? snapshot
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
                onNewReset?(notice)
            }
        }
    }

    func use(_ provider: ProviderID) {
        guard let clicked = visibleSnapshot(provider), confirms(provider) else { return }
        // The account can change while the confirmation is open.
        let current = visibleSnapshot(provider)
        Task {
            guard let use = await center.use(confirmed: clicked, current: current) else { return }
            if use.outcome.usedReset && !Self.isDemo { AnalyticsService.shared.recordResetUsed() }
            if use.needsRefresh { await viewModel?.refreshAfterReset(provider) }
        }
    }

    private func visibleSnapshot(_ provider: ProviderID) -> UsageSnapshot? {
        viewModel?.visibleSnapshots.first { $0.provider == provider }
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
        guard Self.isDemo, let snapshot = visibleSnapshot(.openai) else { return }
        Task { _ = await center.announce(ResetDemo.arrival(for: .openai), in: snapshot) }
    }

    func addDemoReset() {
        guard let demo = Self.demo,
              let provider = [ProviderID.claude, .openai].filter({ visibleSnapshot($0) != nil }).randomElement() else { return }
        demo.add(to: provider)
        guard let snapshot = visibleSnapshot(provider) else { return }
        center.received(snapshot)
        viewModel?.objectWillChange.send()
        let tells = ResetSettings.tellsAboutNew()
        Task {
            guard tells else { return await center.readDetails(for: snapshot) }
            guard let notice = await center.announce(ResetDemo.arrival(for: provider), in: snapshot) else { return }
            viewModel?.notifications.post(notice)
            onNewReset?(notice)
        }
    }
    #endif
}
