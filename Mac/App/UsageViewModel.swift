import Foundation
import Combine
import Network
import WidgetKit
import UsageCore

@MainActor
final class UsageViewModel: ObservableObject {
    static let appGroupID = "group.com.gilad.agentusage"
    static let urgentTick: TimeInterval = 120

    @Published var board: UsageBoard
    @Published private(set) var accountNames: [ProviderID: String] = [:]
    @Published private(set) var nextTick: Date = Date()
    @Published private(set) var history: UsageHistory

    let alerts = AlertCenter()
    let resets: ResetActions

    private let registry: ProviderRegistry
    private let store: SnapshotStore
    let notifications: NotificationManager
    private let thresholds = ThresholdMonitor()
    private var timer: Timer?
    private var tickInterval = RefreshIntervals.seconds
    private var urgent: Set<ProviderID> = []
    private let pathMonitor = NWPathMonitor()
    private var wasConnected = true
    private var recoveryTask: Task<Void, Never>?
    @Published private var recoveringProviders: Set<ProviderID> = []
    @Published private var inFlight: Task<Void, Never>?
    var isRefreshing: Bool { inFlight != nil }

    init() {
        self.registry = Self.makeRegistry()
        let containerURL = StorageLocation.containerURL(appGroupID: Self.appGroupID)
        self.store = SnapshotStore(containerURL: containerURL)
        self.resets = ResetActions(containerURL: containerURL)
        self.notifications = NotificationManager()
        self.board = store.load() ?? UsageBoard()
        self.history = store.loadHistory()
        resets.viewModel = self
        notifications.requestAuthorization()
        start()
        if !DemoMode.isOn { startNetworkMonitoring() }
    }

    private static func makeRegistry() -> ProviderRegistry {
        #if DEBUG
        if DemoMode.isOn { return ProviderRegistry(providers: DemoProvider.all()) }
        #endif
        let endpoints = ServiceEndpoints.resolve(environment: ProcessInfo.processInfo.environment)
        let showAccount: @Sendable () -> Bool = {
            UserDefaults.standard.bool(forKey: DesktopPanelView.showAccountKey)
        }
        return ProviderRegistry.makeDefault(
            tokenReader: SecurityCLITokenReader(),
            codexAuthReader: FileCodexAuthReader(includeAccountEmail: showAccount),
            grokAuthReader: FileGrokAuthReader(),
            geminiAuthReader: FileGeminiAuthReader(includeAccountEmail: showAccount),
            httpClient: URLSessionHTTPClient(),
            claudeBaseURL: endpoints.claude,
            openAIBaseURL: endpoints.openAI,
            claudeRenewer: ClaudeCodeRenewer(isEnabled: { ProviderSettings.renewsClaudeToken() }),
            codexRenewer: CodexRenewer(isEnabled: { ProviderSettings.renewsOpenAIToken() },
                                       connect: { await ResetActions.codexConnection() }))
    }

    private func startNetworkMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor in
                guard let self, connected != self.wasConnected else { return }
                self.wasConnected = connected
                self.recoveryTask?.cancel()
                self.recoveringProviders = []
                if connected { self.recoverConnection() }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.gilad.agentusage.network"))
    }

    private func recoverConnection() {
        recoveryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var pending = registry.providers.filter { ProviderSettings.isEnabled($0.id) }
            while !pending.isEmpty {
                if let inFlight { await inFlight.value }
                guard !Task.isCancelled else { return }
                pending.removeAll { !ProviderSettings.isEnabled($0.id) }
                recoveringProviders = Set(pending.map(\.id))
                let now = Date()
                guard let next = UsageRefresher.nextRefreshDate(board, providers: pending, now: now,
                                                                urgent: activeUrgent) else { break }
                let delay = next.timeIntervalSince(now)
                if delay > 0 {
                    do {
                        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    } catch { return }
                    continue
                }
                pending.removeAll {
                    UsageRefresher.nextRequestDate(self.board, provider: $0, now: now, urgent: self.activeUrgent) <= now
                }
                await refresh()
            }
            guard !Task.isCancelled else { return }
            recoveringProviders = []
            recoveryTask = nil
        }
    }

    func start() {
        let waits = UsageRefresher.manualWaitEnd(board, providers: enabledProviders) != nil
        Task {
            await refresh(manual: true)
            if UserDefaults.standard.bool(forKey: DesktopPanelView.showAccountKey), accountNames.isEmpty {
                accountDisplaySettingChanged(enabled: true)
            }
            #if DEBUG
            raiseDebugLowFuel()
            resets.announceDemo()
            #endif
            if waits { await refreshAfterManualWait() }
        }
        scheduleTimer()
    }

    private func refreshAfterManualWait() async {
        while let inFlight { await inFlight.value }
        // A provider turned on in the meantime starts the shared wait again.
        while let end = UsageRefresher.manualWaitEnd(board, providers: enabledProviders) {
            try? await Task.sleep(nanoseconds: UInt64((max(0, end.timeIntervalSinceNow) + 0.1) * 1_000_000_000))
            while let inFlight { await inFlight.value }
        }
        await refresh(manual: true)
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let interval = urgent.isEmpty ? RefreshIntervals.seconds : Self.urgentTick
        tickInterval = interval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.nextTick = Date().addingTimeInterval(interval)
                await self?.refresh()
            }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        nextTick = Date().addingTimeInterval(interval)
    }

    func nextRefresh(for provider: ProviderID) -> Date {
        guard let registered = registry.providers.first(where: { $0.id == provider }) else { return nextTick }
        let eligible = UsageRefresher.nextRequestDate(board, provider: registered, urgent: activeUrgent)
        if recoveringProviders.contains(provider) { return eligible }
        guard eligible > nextTick else { return nextTick }
        // The timer only fetches on its ticks, so a provider waiting past one tick goes on a later one.
        let ticks = (eligible.timeIntervalSince(nextTick) / tickInterval).rounded(.up)
        return nextTick.addingTimeInterval(ticks * tickInterval)
    }

    func emptyAt(_ provider: ProviderID, _ limit: UsageLimit, now: Date) -> Date? {
        guard TimeToEmptySettings.isEnabled() else { return nil }
        #if DEBUG
        if Self.debugForecast { return debugEmptyAt(provider, limit.id, now: now) }
        #endif
        guard let snapshot = board.snapshot(for: provider), snapshot.status == .ok else { return nil }
        return UsageForecast.emptyAt(limit: limit, samples: history.samples(for: provider, limitID: limit.id), now: now)
    }

    func lowFuelTime(_ provider: ProviderID, now: Date) -> Date? {
        guard TimeToEmptySettings.isEnabled() else { return nil }
        #if DEBUG
        if Self.debugForecast { return provider == .openai ? now.addingTimeInterval(25 * 60) : nil }
        #endif
        guard let snapshot = board.snapshot(for: provider) else { return nil }
        return UsageForecast.lowFuelTime(for: snapshot, history: history, now: now)
    }

    private var enabledProviders: [any UsageProvider] {
        registry.providers.filter { ProviderSettings.isEnabled($0.id) }
    }

    private var activeUrgent: Set<ProviderID> {
        TimeToEmptySettings.isEnabled() ? urgent : []
    }

    private func updateUrgent(now: Date) {
        var next: Set<ProviderID> = []
        if TimeToEmptySettings.isEnabled() {
            for provider in registry.providers where provider.fastMinimumInterval != nil && ProviderSettings.isEnabled(provider.id) {
                if let snapshot = board.snapshot(for: provider.id),
                   UsageForecast.isUrgent(snapshot, history: history, now: now) {
                    next.insert(provider.id)
                }
            }
        }
        for provider in next.subtracting(urgent).sorted(by: { $0.rawValue < $1.rawValue }) {
            UsageLog.note("sampling \(provider.rawValue) fast=on")
        }
        for provider in urgent.subtracting(next).sorted(by: { $0.rawValue < $1.rawValue }) {
            UsageLog.note("sampling \(provider.rawValue) fast=off")
        }
        urgent = next
    }

    func manualDebounceEnd(now: Date = Date()) -> Date? {
        guard let next = UsageRefresher.nextRefreshDate(board, providers: enabledProviders, now: now, manual: true),
              next > now else { return nil }
        return next
    }

    func diagnosticsReport(now: Date = Date()) -> String {
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        let token = DemoMode.isOn ? .failure(TokenReaderError.notFound)
            : Result(catching: { try SecurityCLITokenReader().readClaudeToken() })
        return DiagnosticsReport.render(appVersion: version,
                                        osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                                        now: now,
                                        keychainEntries: DemoMode.isOn ? [] : ClaudeKeychainEntries.list(),
                                        tokenStatus: DiagnosticsReport.tokenStatus(token, now: now),
                                        board: board,
                                        recentLog: UsageLog.recentLines(),
                                        setup: DiagnosticsReport.setupSection(
                                            tools: CLITool.allCases, lookups: SetupTraceStore.shared.lookups,
                                            installs: SetupTraceStore.shared.installs,
                                            home: FileManager.default.homeDirectoryForCurrentUser.path, windows: false))
    }

    /// Snapshots for enabled providers only; disabled providers stay hidden everywhere.
    var visibleSnapshots: [UsageSnapshot] {
        board.snapshots.filter { ProviderSettings.isEnabled($0.provider) }.map(resets.shown)
    }

    var refreshCounter: RefreshCounter {
        RefreshCounter(rows: visibleSnapshots, nextRefresh: nextRefresh)
    }

    func accountDisplaySettingChanged(enabled: Bool) {
        let providers = registry.providers
        guard enabled else {
            accountNames = [:]
            for provider in providers { provider.clearAccountDisplayName() }
            return
        }
        let enabledProviders = providers.filter { ProviderSettings.isEnabled($0.id) }
        Task {
            let resolved = await Task.detached {
                var names: [ProviderID: String] = [:]
                for provider in enabledProviders {
                    if let account = provider.resolveAccountDisplayName() {
                        names[provider.id] = account
                    }
                }
                return names
            }.value
            guard UserDefaults.standard.bool(forKey: DesktopPanelView.showAccountKey) else { return }
            accountNames = resolved
        }
    }

    /// A refresh already under way can hold the count from before the reset, and one inside the request floor fetches nothing.
    func refreshAfterReset(_ provider: ProviderID) async {
        if let inFlight { await inFlight.value }
        if let registered = registry.providers.first(where: { $0.id == provider }) {
            let wait = UsageRefresher.nextRequestDate(board, provider: registered, manual: true).timeIntervalSinceNow
            if wait > 0, wait <= registered.manualMinimumInterval {
                try? await Task.sleep(nanoseconds: UInt64((wait + 0.1) * 1_000_000_000))
            }
        }
        // A refresh that began during the wait may not be a manual one for this provider.
        await refreshAfterCurrent(asking: [provider])
    }

    /// A refresh already under way can have started before the provider was turned on.
    func refreshAfterCurrent(asking: Set<ProviderID>, signedIn: Set<ProviderID> = []) async {
        while let inFlight { await inFlight.value }
        await refresh(manual: true, asking: asking, signedIn: signedIn)
    }

    func refresh(manual: Bool = false, asking: Set<ProviderID> = [], signedIn: Set<ProviderID> = []) async {
        if let inFlight { return await inFlight.value }
        let task = Task { @MainActor in
            let previous = board
            let enabledProviders = self.enabledProviders
            let updated = await UsageRefresher.refresh(board, providers: enabledProviders,
                                                       manual: manual, urgent: activeUrgent, asking: asking, signedIn: signedIn)
            board = updated
            if UserDefaults.standard.bool(forKey: DesktopPanelView.showAccountKey) {
                var names: [ProviderID: String] = [:]
                for provider in enabledProviders {
                    if let account = provider.accountDisplayName() {
                        names[provider.id] = account
                    }
                }
                accountNames = names
            } else {
                accountNames = [:]
            }
            AnalyticsService.shared.record(updated, since: previous)
            try? store.save(updated)
            let now = Date()
            var recorded = history
            for snapshot in updated.snapshots { recorded.record(snapshot, now: now) }
            history = recorded
            try? store.saveHistory(recorded)
            let crossings = thresholds.crossings(in: updated)
            notifications.post(crossings)
            alerts.raise(crossings, criticalIf: thresholds.isCritical, at: now)
            let lowFuel = thresholds.lowFuelWarnings(in: updated, history: recorded, now: now)
            AnalyticsService.shared.recordLowFuel(lowFuel.count)
            notifications.post(lowFuel: lowFuel, now: now)
            alerts.raise(lowFuel: lowFuel, at: now)
            let fresh = updated.freshSnapshots(since: previous)
            resets.received(fresh, arrivals: ResetActions.isDemo ? [] : thresholds.resetArrivals(in: fresh))
            WidgetCenter.shared.reloadAllTimelines()
            let wasUrgent = !urgent.isEmpty
            updateUrgent(now: now)
            if updated.hasRequests(since: previous) || wasUrgent != !urgent.isEmpty { scheduleTimer() }
            inFlight = nil
        }
        inFlight = task
        await task.value
    }

    #if DEBUG
    private static let debugForecast = ProcessInfo.processInfo.environment["GAS_DEBUG_FORECAST"] != nil

    private func debugEmptyAt(_ provider: ProviderID, _ limitID: String, now: Date) -> Date? {
        if provider == .claude && limitID == "session" { return now.addingTimeInterval(130 * 60) }
        if provider == .openai && limitID == board.snapshot(for: .openai)?.headlineLimit?.id { return now.addingTimeInterval(25 * 60) }
        return nil
    }

    private func raiseDebugLowFuel() {
        guard Self.debugForecast, TimeToEmptySettings.isEnabled(),
              let limit = board.snapshot(for: .openai)?.headlineLimit else { return }
        let now = Date()
        let warning = LowFuelWarning(provider: .openai, limit: limit, emptyAt: now.addingTimeInterval(25 * 60))
        notifications.post(lowFuel: [warning], now: now)
        alerts.raise(lowFuel: [warning], at: now)
    }
    #endif
}
