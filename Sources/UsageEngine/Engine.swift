import Foundation
import UsageCore

public protocol MessageSink: Sendable {
    func send(_ message: OutboundMessage)
}

public struct EngineDependencies {
    public var providers: [any UsageProvider]
    public var store: SnapshotStore?
    public var settings: SettingsStore
    public var alertStore: AlertStateStore?
    public var clock: @Sendable () -> Date
    public var sink: any MessageSink
    public var appVersion: String
    public var platform: EnginePlatform
    public var osVersion: String
    public var calendar: Calendar
    public var credentialFiles: @Sendable () -> [CredentialFileSummary]
    public var setupBackend: any SetupBackend
    public var setupTraceStore: SetupTraceStore
    public var setupSleep: @Sendable (TimeInterval) async -> Void
    public var fileWriter: FileWriter
    public var whatsNewForced: Bool
    public var updates: UpdateServices
    public var seasonOverride: SeasonOverride?
    public var resets: ResetServices

    public init(providers: [any UsageProvider], store: SnapshotStore?, settings: SettingsStore,
                alertStore: AlertStateStore?, clock: @escaping @Sendable () -> Date = { Date() },
                sink: any MessageSink, appVersion: String, platform: EnginePlatform = .current,
                osVersion: String = EngineDependencies.currentOSVersion,
                calendar: Calendar = .current,
                credentialFiles: @escaping @Sendable () -> [CredentialFileSummary] = { [] },
                setupBackend: any SetupBackend = UnsupportedSetupBackend(),
                setupTraceStore: SetupTraceStore = .shared,
                setupSleep: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
                    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                },
                fileWriter: FileWriter = FileWriter(), whatsNewForced: Bool = false,
                updates: UpdateServices = .disabled, seasonOverride: SeasonOverride? = nil,
                resets: ResetServices = .disabled) {
        self.providers = providers
        self.store = store
        self.settings = settings
        self.alertStore = alertStore
        self.clock = clock
        self.sink = sink
        self.appVersion = appVersion
        self.platform = platform
        self.osVersion = osVersion
        self.calendar = calendar
        self.credentialFiles = credentialFiles
        self.setupBackend = setupBackend
        self.setupTraceStore = setupTraceStore
        self.setupSleep = setupSleep
        self.fileWriter = fileWriter
        self.whatsNewForced = whatsNewForced
        self.updates = updates
        self.seasonOverride = seasonOverride
        self.resets = resets
    }

    public static var currentOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
}

/// What the Mac app's `UsageViewModel`, `ThresholdMonitor` and `AlertCenter` do, without a UI.
public actor Engine {
    public static let tick: TimeInterval = 5 * 60
    public static let urgentTick: TimeInterval = 120
    public static let heartbeat: TimeInterval = 60
    public static let saveRetry: TimeInterval = 30

    private let dependencies: EngineDependencies
    private var settings: SettingsStore
    private var board: UsageBoard
    private var history: UsageHistory
    private var alertState: NotificationState
    private(set) var nextTick: Date
    private(set) var tickInterval: TimeInterval = Engine.tick
    private var urgent: Set<ProviderID> = []
    private var inFlight: Task<Void, Never>?
    private var wasConnected = true
    private var recoveryPending: [ProviderID]?
    private var recovering: Set<ProviderID> = []
    private var launchRetry: Date?
    private var alerts: [ProviderID: ActiveAlert] = [:]
    private var alertsEndAt: Date?
    private var lastStateAt: Date?
    private var lastManualAllowed = true
    private let setupBoard = SetupBoard()
    private var setupCenterTask: Task<SetupCenter, Never>?
    private var setupTasks: [UUID: Task<Void, Never>] = [:]
    private var emittedSetupVersion = 0
    private var openSetupRequest = 0
    private var firstRunReady = false
    private let freshInstall: Bool
    private var whatsNewForced: Bool
    private var alertSave = SaveStatus("alert state")
    private var boardSave = SaveStatus("usage board")
    private var historySave = SaveStatus("usage history")
    private var nextSaveRetry = Date.distantPast
    private let installedVersion: AppVersion?
    private let updateDownloader: UpdateDownloader
    private var updatePhase: UpdatePhase
    private var updateSchedule: UpdateSchedule
    private var updateCheck: Task<Void, Never>?
    private var updateInstall: Task<Void, Never>?
    private var installingSince: Date?
    private var nextSeasonChange: Date
    private let resets: EngineResets
    private var resetTasks: [UUID: Task<Void, Never>] = [:]
    private var resetRefreshes: Set<ProviderID> = []
    private var emittedResets: [ProviderID: OfferedResets] = [:]

    public init(_ dependencies: EngineDependencies) {
        self.dependencies = dependencies
        self.settings = dependencies.settings
        self.board = dependencies.store?.load() ?? UsageBoard()
        self.history = dependencies.store?.loadHistory() ?? UsageHistory()
        self.alertState = dependencies.alertStore?.load() ?? NotificationState()
        self.nextTick = dependencies.clock().addingTimeInterval(Engine.tick)
        self.freshInstall = !dependencies.settings.bool(SettingKey.setupShown)
        self.whatsNewForced = dependencies.whatsNewForced
        let start = dependencies.clock()
        self.installedVersion = AppVersion(dependencies.appVersion) ?? dependencies.updates.fallbackInstalled
        self.updateDownloader = UpdateDownloader(directory: Self.updatesFolder(dependencies.settings), platform: .windows,
                                                 fetch: dependencies.updates.fetch)
        self.updatePhase = dependencies.updates.initialPhase
        self.updateSchedule = UpdateSchedule(start: start)
        if case .installing = dependencies.updates.initialPhase { installingSince = start }
        self.nextSeasonChange = SeasonalTheme.nextChange(after: start, calendar: dependencies.calendar)
        self.resets = EngineResets(dependencies.resets, clock: dependencies.clock, writer: dependencies.fileWriter)
    }

    static func updatesFolder(_ settings: SettingsStore) -> URL {
        settings.fileURL.deletingLastPathComponent().appendingPathComponent(UpdateSettings.folderName, isDirectory: true)
    }

    private var now: Date { dependencies.clock() }

    private var providers: [any UsageProvider] {
        dependencies.providers.filter { settings.providers.contains($0.id) }
    }

    private var enabledProviders: [any UsageProvider] {
        providers.filter { settings.isEnabled($0.id) }
    }

    private var activeUrgent: Set<ProviderID> {
        settings.showsTimeToEmpty ? urgent : []
    }

    // MARK: lifecycle

    public func start() {
        resets.center.onChange = { [weak self] in
            Task { await self?.resetsChanged() }
        }
        send(.hello(HelloMessage(engineVersion: dependencies.appVersion, platform: dependencies.platform.rawValue)))
        UpdateFolder.empty(Self.updatesFolder(settings))
        scheduleTimer()
        emitState()
        launchRetry = UsageRefresher.manualWaitEnd(board, providers: enabledProviders, now: now)
        let first = startRefresh(manual: true)
        if !settings.bool(SettingKey.setupShown) {
            launch(.firstRun(first))
        } else if hasAutomaticProvider {
            launch(.followInstalled(first))
        }
        if resets.demo != nil {
            followResets {
                await first.value
                await self.announceDemoReset()
            }
        }
    }

    /// Returns false when the engine should stop.
    public func handle(line: String) -> Bool {
        guard let message = MessageCodec.decodeInbound(line) else {
            UsageLog.note("engine ignored a line it could not read")
            return true
        }
        return handle(message)
    }

    @discardableResult
    public func handle(_ message: InboundMessage) -> Bool {
        switch message {
        case .quit:
            return false
        case .refresh:
            startRefresh(manual: true)
        case .setSetting(let key, let value):
            applySetting(key, value)
        case .setProviderEnabled(let provider, let enabled):
            applySetting(SettingKey.providerEnabled(provider), .bool(enabled))
        case .copyDiagnostics:
            send(.diagnostics(DiagnosticsMessage(text: diagnosticsReport())))
        case .menuOpened:
            break
        case .networkChanged(let connected):
            networkChanged(connected: connected)
        case .setupInspect:
            launch(.inspect(settings.providers))
        case .setup(let provider, let action):
            setup(provider, action)
        case .signIn(let provider):
            if settings.providers.contains(provider) { launch(.signIn(provider)) }
        case .whatsNewSeen:
            whatsNewForced = false
            settings.markWhatsNewSeen(WhatsNewNotes.revision)
        case .update(let action):
            update(action)
        case .useReset(let provider, let confirmed, let offer):
            if confirmed, let offer, ResetCenter.providers.contains(provider) {
                followResets { await self.useReset(provider, offer: offer) }
            }
        case .resetsSeen:
            resets.center.menuOpened()
        }
        emitState()
        return true
    }

    /// Runs whatever is due: the refresh tick, the refresh after a reset, network recovery, alert expiry and the once-a-minute state.
    public func poll() {
        let now = self.now
        var changed = false
        if let end = alertsEndAt, now >= end {
            alerts.removeAll()
            alertsEndAt = nil
            changed = true
        }
        resetRefreshStep(now: now)
        launchRetryStep(now: now)
        if now >= nextTick {
            nextTick = now.addingTimeInterval(tickInterval)
            startRefresh(manual: false)
        }
        if recoveryStep(now: now) { changed = true }
        retryFailedSaves(now: now)
        if lastManualAllowed != (manualDebounceEnd(now: now) == nil) { changed = true }
        if setupBoard.version != emittedSetupVersion { changed = true }
        if updateSchedule.due(now) { checkForUpdate(manual: false) }
        if installerTimedOut(now: now) { changed = true }
        if now >= nextSeasonChange {
            nextSeasonChange = SeasonalTheme.nextChange(after: now, calendar: dependencies.calendar)
            changed = true
        }
        if changed || lastStateAt.map({ now.timeIntervalSince($0) >= Self.heartbeat }) ?? true {
            emitState()
        }
    }

    public func waitForIdle() async {
        while true {
            if let task = inFlight {
                await task.value
            } else if let task = setupTasks.values.first ?? resetTasks.values.first {
                await task.value
            } else if let task = updateCheck ?? updateInstall {
                await task.value
            } else {
                break
            }
        }
        setupChanged()
        resetsChanged()
    }

    // MARK: refresh

    @discardableResult
    private func startRefresh(manual: Bool, asking: Set<ProviderID> = [], signedIn: Set<ProviderID> = []) -> Task<Void, Never> {
        if let inFlight { return inFlight }
        let task = Task { await self.performRefresh(manual: manual, asking: asking, signedIn: signedIn) }
        inFlight = task
        emitState()
        return task
    }

    private func performRefresh(manual: Bool, asking: Set<ProviderID>, signedIn: Set<ProviderID>) async {
        let previous = board
        let updated = await UsageRefresher.refresh(board, providers: enabledProviders, now: now,
                                                   manual: manual, urgent: activeUrgent, asking: asking, signedIn: signedIn)
        board = updated
        saveBoard()
        let now = self.now
        var recorded = history
        for snapshot in updated.snapshots { recorded.record(snapshot, now: now) }
        history = recorded
        saveHistory()
        let crossings = thresholdCrossings(in: updated)
        for message in NotificationTexts.messages(for: crossings) { send(.notify(message)) }
        raise(crossings, at: now)
        let lowFuel = lowFuelWarnings(in: updated, history: recorded, now: now)
        for message in NotificationTexts.messages(for: lowFuel, now: now) { send(.notify(message)) }
        raise(lowFuel: lowFuel, at: now)
        receiveResets(updated.freshSnapshots(since: previous))
        let wasUrgent = !urgent.isEmpty
        updateUrgent(now: now)
        if updated.hasRequests(since: previous) || wasUrgent != !urgent.isEmpty { scheduleTimer() }
        inFlight = nil
        emitState()
    }

    private func scheduleTimer() {
        tickInterval = urgent.isEmpty ? Self.tick : Self.urgentTick
        nextTick = now.addingTimeInterval(tickInterval)
    }

    private func updateUrgent(now: Date) {
        var next: Set<ProviderID> = []
        if settings.showsTimeToEmpty {
            for provider in enabledProviders where provider.fastMinimumInterval != nil {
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

    func nextRefresh(for provider: ProviderID) -> Date {
        guard let registered = providers.first(where: { $0.id == provider }) else { return nextTick }
        let eligible = UsageRefresher.nextRequestDate(board, provider: registered, now: now, urgent: activeUrgent)
        if recovering.contains(provider) { return eligible }
        guard eligible > nextTick else { return nextTick }
        // The tick only fetches on its ticks, so a provider waiting past one tick goes on a later one.
        let ticks = (eligible.timeIntervalSince(nextTick) / tickInterval).rounded(.up)
        return nextTick.addingTimeInterval(ticks * tickInterval)
    }

    func manualDebounceEnd(now: Date) -> Date? {
        guard let next = UsageRefresher.nextRefreshDate(board, providers: enabledProviders, now: now, manual: true),
              next > now else { return nil }
        return next
    }

    private func launchRetryStep(now: Date) {
        guard let retry = launchRetry, retry <= now, inFlight == nil else { return }
        // A provider turned on in the meantime starts the shared wait again.
        launchRetry = UsageRefresher.manualWaitEnd(board, providers: enabledProviders, now: now)
        if launchRetry == nil { startRefresh(manual: true) }
    }

    // MARK: network recovery

    private func networkChanged(connected: Bool) {
        guard connected != wasConnected else { return }
        wasConnected = connected
        recoveryPending = nil
        recovering = []
        if connected {
            recoveryPending = enabledProviders.map(\.id)
            recoveryStep(now: now)
        }
    }

    /// One pass of the Mac app's `recoverConnection` loop; true when the providers waiting on it changed.
    @discardableResult
    private func recoveryStep(now: Date) -> Bool {
        guard var pending = recoveryPending, inFlight == nil else { return false }
        let before = recovering
        pending.removeAll { !settings.isEnabled($0) }
        let waiting = providers.filter { pending.contains($0.id) }
        guard !pending.isEmpty,
              let next = UsageRefresher.nextRefreshDate(board, providers: waiting, now: now, urgent: activeUrgent) else {
            recoveryPending = nil
            recovering = []
            return before != recovering
        }
        recovering = Set(pending)
        if next <= now {
            pending.removeAll { id in
                guard let provider = waiting.first(where: { $0.id == id }) else { return true }
                return UsageRefresher.nextRequestDate(board, provider: provider, now: now, urgent: activeUrgent) <= now
            }
            startRefresh(manual: false)
        }
        recoveryPending = pending
        return before != recovering
    }

    // MARK: alerts

    private func thresholdCrossings(in board: UsageBoard) -> [ThresholdCrossing] {
        var state = alertState
        var crossings: [ThresholdCrossing] = []
        for snapshot in board.snapshots where snapshot.status == .ok && isVisible(snapshot.provider) {
            crossings += ThresholdEvaluator.evaluate(snapshot, state: &state,
                                                     warning: settings.warningThreshold,
                                                     critical: settings.criticalThreshold)
        }
        saveAlertState(state)
        return crossings
    }

    private func lowFuelWarnings(in board: UsageBoard, history: UsageHistory, now: Date) -> [LowFuelWarning] {
        guard settings.showsTimeToEmpty else { return [] }
        var state = alertState
        var warnings: [LowFuelWarning] = []
        for snapshot in board.snapshots where isVisible(snapshot.provider) {
            warnings += LowFuelEvaluator.evaluate(snapshot, history: history, state: &state, now: now)
        }
        saveAlertState(state)
        return warnings
    }

    private func saveAlertState(_ state: NotificationState) {
        guard state != alertState else { return }
        alertState = state
        saveAlertState()
    }

    private func saveAlertState() {
        guard let store = dependencies.alertStore else { return }
        alertSave.record(saved: store.save(alertState))
    }

    private func raise(_ crossings: [ThresholdCrossing], at now: Date) {
        guard !crossings.isEmpty else { return }
        for crossing in crossings {
            let existing = alerts[crossing.provider]
            alerts[crossing.provider] = ActiveAlert(start: now, critical: existing?.critical == true || crossing.level == .critical,
                                                    lowFuel: existing?.lowFuel == true)
        }
        alertsEndAt = now.addingTimeInterval(AlertBlink.duration)
    }

    private func raise(lowFuel warnings: [LowFuelWarning], at now: Date) {
        guard !warnings.isEmpty else { return }
        for warning in warnings {
            alerts[warning.provider] = ActiveAlert(start: now, critical: alerts[warning.provider]?.critical == true, lowFuel: true)
        }
        alertsEndAt = now.addingTimeInterval(AlertBlink.duration)
    }

    private func isVisible(_ provider: ProviderID) -> Bool {
        settings.providers.contains(provider) && settings.isEnabled(provider)
    }

    // MARK: resets

    private func receiveResets(_ fresh: [UsageSnapshot]) {
        var state = alertState
        for snapshot in fresh where snapshot.resets != nil || resets.demo != nil {
            let arrival = resets.received(snapshot, alertState: &state)
            followResets { await self.tell(arrival, in: snapshot) }
        }
        saveAlertState(state)
    }

    /// Reads the expiry date from the CLI, which can take seconds, so no refresh waits for it.
    private func tell(_ arrival: ResetArrival?, in snapshot: UsageSnapshot) async {
        guard let arrival, settings.tellsAboutNewResets else { return await resets.readDetails(for: snapshot) }
        if let message = await resets.announce(arrival, in: snapshot) { send(.notify(message)) }
    }

    private func announceDemoReset() async {
        guard let snapshot = board.snapshot(for: .openai) else { return }
        _ = await resets.announce(ResetDemo.arrival(for: .openai), in: snapshot)
    }

    private func useReset(_ provider: ProviderID, offer: String) async {
        guard isVisible(provider), let snapshot = board.snapshot(for: provider),
              await resets.use(snapshot, offer: offer) else { return }
        resetRefreshes.insert(provider)
        resetRefreshStep(now: now)
    }

    /// A refresh already under way can hold the count from before the reset, and one inside the request floor fetches nothing.
    private func resetRefreshStep(now: Date) {
        resetRefreshes = resetRefreshes.filter(settings.isEnabled)
        guard !resetRefreshes.isEmpty, inFlight == nil else { return }
        let due = enabledProviders.filter {
            resetRefreshes.contains($0.id) && UsageRefresher.nextRequestDate(board, provider: $0, now: now, manual: true) <= now
        }
        guard !due.isEmpty else { return }
        resetRefreshes.subtract(due.map(\.id))
        startRefresh(manual: true, asking: Set(due.map(\.id)))
    }

    /// The engine keeps each task so tests can wait for it.
    private func followResets(_ work: @escaping @Sendable () async -> Void) {
        let id = UUID()
        resetTasks[id] = Task {
            await work()
            self.resetTasks[id] = nil
            self.resetsChanged()
        }
    }

    private func resetStates() -> [ProviderID: OfferedResets] {
        var states: [ProviderID: OfferedResets] = [:]
        for snapshot in board.snapshots where isVisible(snapshot.provider) { states[snapshot.provider] = resets.state(for: snapshot) }
        return states
    }

    private func resetsChanged() {
        if resetStates() != emittedResets { emitState() }
    }

    // MARK: saving

    private var folder: URL { settings.fileURL.deletingLastPathComponent() }

    private func saveBoard() {
        guard let store = dependencies.store else { return }
        let board = self.board
        boardSave.record(saved: dependencies.fileWriter.save(folder.appendingPathComponent(EngineBootstrap.boardFile)) {
            try store.save(board)
        })
    }

    private func saveHistory() {
        guard let store = dependencies.store else { return }
        let history = self.history
        historySave.record(saved: dependencies.fileWriter.save(folder.appendingPathComponent(EngineBootstrap.historyFile)) {
            try store.saveHistory(history)
        })
    }

    /// A save that failed is tried again now and then; the values in memory stay the truth meanwhile.
    private func retryFailedSaves(now: Date) {
        guard settings.needsSave || alertSave.failing || boardSave.failing || historySave.failing,
              now >= nextSaveRetry else { return }
        nextSaveRetry = now.addingTimeInterval(Self.saveRetry)
        settings.retrySave()
        if alertSave.failing { saveAlertState() }
        if boardSave.failing { saveBoard() }
        if historySave.failing { saveHistory() }
    }

    // MARK: settings

    private func applySetting(_ key: String, _ value: JSONValue, refreshing: Bool = true) {
        let provider = settings.providers.first { SettingKey.providerEnabled($0) == key }
        switch settings.set(key, value) {
        case .rejected:
            UsageLog.note("engine rejected a setting value for \(Sanitizer.label(key))")
        case .changed:
            if let provider {
                if !settings.isEnabled(provider) {
                    launch(.turnOff(provider))
                } else if refreshing {
                    refreshAfterTurningOn(provider)
                }
            }
            // A new user is never greeted with notes about changes they never saw.
            if freshInstall, key == SettingKey.setupShown, value == .bool(true) {
                settings.markWhatsNewSeen(WhatsNewNotes.revision)
            }
        case .unchanged:
            break
        }
    }

    // MARK: updates

    private func update(_ action: UpdateAction) {
        switch action {
        case .check: checkForUpdate(manual: true)
        case .install: installUpdate()
        case .later: skipUpdate()
        }
    }

    /// The Mac `UpdateModel.check`: automatic checks follow the setting, a manual one ignores "Later".
    private func checkForUpdate(manual: Bool) {
        guard manual || settings.bool(SettingKey.checkForUpdates), let installed = installedVersion, updateCheck == nil else { return }
        switch updatePhase {
        case .checking, .downloading, .installing: return
        default: break
        }
        if manual { updatePhase = .checking }
        let source = dependencies.updates.source
        updateCheck = Task {
            let result: Result<ReleaseInfo, Error>
            do { result = .success(try await source.latest()) } catch { result = .failure(error) }
            self.finishCheck(result, manual: manual, installed: installed)
        }
    }

    private func finishCheck(_ result: Result<ReleaseInfo, Error>, manual: Bool, installed: AppVersion) {
        updateCheck = nil
        let before = updatePhase
        var next: UpdatePhase?
        switch result {
        case .success(let latest):
            UsageLog.note("update check latest=\(latest.version) installed=\(installed)")
            let skipped = manual ? nil : settings.skippedUpdateVersion
            switch UpdateDecision.decide(installed: installed, latest: latest, skipped: skipped) {
            case .available(let release): next = .available(release)
            case .upToDate, .skipped: next = manual ? .upToDate : .idle
            }
        case .failure(ReleaseCheckError.noUsableRelease):
            // A release without this system's installer is no update for it.
            UsageLog.note("update check latest=none installed=\(installed)")
            next = manual ? .upToDate : .idle
        case .failure(let error):
            UsageLog.note("update check failed: \(UpdateFailure.logCategory(error))")
            if manual { next = .checkFailed(UpdateFailure.check(error)) }
        }
        switch updatePhase {
        case .downloading, .installing: return
        default: break
        }
        if let next { updatePhase = next }
        if updatePhase != before || manual { emitState() }
    }

    private func installUpdate() {
        guard updateInstall == nil else { return }
        let release: ReleaseInfo
        switch updatePhase {
        case .available(let candidate), .failed(let candidate, _): release = candidate
        default: return
        }
        updatePhase = .downloading(release)
        updateInstall = Task { await self.performInstall(release) }
    }

    private func performInstall(_ release: ReleaseInfo) async {
        guard UpdateFolder.prepare(Self.updatesFolder(settings)) else {
            UsageLog.note("update download failed: folder")
            return finishInstall(.failed(release, .saving))
        }
        let verified: (file: URL, sha256: String)
        do {
            verified = try await updateDownloader.downloadVerified(release)
        } catch {
            UsageLog.note("update download failed: \(UpdateFailure.logCategory(error))")
            return finishInstall(.failed(release, UpdateFailure.download(error)))
        }
        UsageLog.note("update downloaded \(release.version)")
        // Checked again right before it runs, so a file changed on disk since the download is never started.
        guard UpdateDownloader.fileMatches(verified.file, sha256: verified.sha256) else {
            try? FileManager.default.removeItem(at: verified.file)
            UsageLog.note("update download failed: checksum")
            return finishInstall(.failed(release, .checksumMismatch))
        }
        guard dependencies.updates.launch(verified.file) else {
            UsageLog.note("update installer did not start")
            return finishInstall(.failed(release, .installerNotStarted))
        }
        UsageLog.note("update installer started \(release.version)")
        installingSince = now
        finishInstall(.installing(release))
    }

    private func finishInstall(_ phase: UpdatePhase) {
        updateInstall = nil
        updatePhase = phase
        emitState()
    }

    private func skipUpdate() {
        guard case .available(let release) = updatePhase else { return }
        settings.skipUpdate(release.version)
        updatePhase = .idle
    }

    /// The installer closes gas when it starts copying; one that never does has failed.
    private func installerTimedOut(now: Date) -> Bool {
        guard case .installing(let release) = updatePhase, let since = installingSince,
              now.timeIntervalSince(since) >= UpdateSettings.installTimeout else { return false }
        UsageLog.note("update installer did not finish")
        installingSince = nil
        updatePhase = .failed(release, .installerTimedOut)
        return true
    }

    // MARK: setup

    enum SetupOperation {
        case firstRun(Task<Void, Never>)
        case followInstalled(Task<Void, Never>)
        case inspect([ProviderID])
        case setUp(ProviderID)
        case tryAgain(ProviderID)
        case use(ProviderID)
        case turnOff(ProviderID)
        case cancel(ProviderID?)
        case signIn(ProviderID)
    }

    private func setup(_ provider: ProviderID?, _ action: SetupAction) {
        if let provider, !settings.providers.contains(provider) { return }
        switch (action, provider) {
        case (.cancel, let provider):
            launch(.cancel(provider))
        case (.setUp, let provider?):
            launch(.setUp(provider))
        case (.tryAgain, let provider?):
            launch(.tryAgain(provider))
        case (.use, let provider?):
            launch(.use(provider))
        case (.dontUse, let provider?):
            applySetting(SettingKey.providerEnabled(provider), .bool(false))
        default:
            break
        }
    }

    /// Setup work runs on the main actor, where `SetupFlow` lives; the engine keeps each task so tests can wait for it.
    private func launch(_ operation: SetupOperation) {
        let id = UUID()
        setupTasks[id] = Task {
            await self.run(operation)
            self.setupTasks[id] = nil
        }
    }

    private func run(_ operation: SetupOperation) async {
        let center = await setupCenter().value
        switch operation {
        case .firstRun(let refresh):
            await refresh.value
            await followInstalled(center: center)
            await inspect(settings.providers, center: center)
            firstRunReady = true
            emitState()
        case .followInstalled(let refresh):
            await refresh.value
            await inspect(followInstalled(center: center), center: center)
        case .inspect(let providers):
            await inspect(providers, center: center)
        case .setUp(let provider) where setupBoard.rows[provider]?.needsFreshSignIn == true:
            await signIn(provider, center: center)
        case .setUp(let provider):
            await center.setUp(provider)
            await setupEnded(provider, center: center)
        case .tryAgain(let provider):
            await center.tryAgain(provider)
            await setupEnded(provider, center: center)
        case .use(let provider):
            applySetting(SettingKey.providerEnabled(provider), .bool(true), refreshing: false)
            emitState()
            await refreshAfterCurrent(asking: [provider])
            await inspect([provider], center: center)
        case .turnOff(let provider):
            await center.turnOff(provider)
        case .cancel(let provider):
            await center.cancel(provider)
        case .signIn(let provider):
            await signIn(provider, center: center)
        }
    }

    private func signIn(_ provider: ProviderID, center: SetupCenter) async {
        let result = await center.signIn(provider, refresh: refreshCallback())
        if result.opened {
            if await result.watch?.value == .signedIn { await inspect([provider], center: center) }
        } else {
            openSetupRequest += 1
            emitState()
            await inspect(settings.providers, center: center)
        }
    }

    private func setupEnded(_ provider: ProviderID, center: SetupCenter) async {
        guard setupBoard.rows[provider] == .ready else { return }
        await inspect(followInstalled(center: center), center: center)
    }

    private var hasAutomaticProvider: Bool { settings.chosenProviderFlags.count < settings.providers.count }

    /// Gives the provider flags the user has not chosen the state of the PC; returns the providers it turned on or off.
    @discardableResult
    private func followInstalled(center: SetupCenter) async -> [ProviderID] {
        let chosen = settings.chosenProviderFlags
        let working = settings.providers.filter { ProviderSeed.works(board.snapshot(for: $0)?.status) }
        let unknown = settings.providers.filter { chosen[$0] == nil && !working.contains($0) }
        let installed = await ProviderSeed.installed(among: unknown) { await center.isInstalled($0) }.union(working)
        let before = settings.enabledProviders
        // Read again: the user can choose during the lookups.
        settings.storeAutomaticProviderFlags(ProviderSeed.flags(providers: settings.providers, chosen: settings.chosenProviderFlags,
                                                                installed: installed))
        let changed = settings.providers.filter { before.contains($0) != settings.isEnabled($0) }
        guard !changed.isEmpty else { return [] }
        UsageLog.note("providers follow the installed tools: \(settings.enabledProviders.map(\.rawValue).joined(separator: " "))")
        emitState()
        let turnedOn = Set(changed.filter(settings.isEnabled))
        if !turnedOn.isEmpty { await refreshAfterCurrent(asking: turnedOn) }
        return changed
    }

    private func turnOnForSetup(_ provider: ProviderID) {
        applySetting(SettingKey.providerEnabled(provider), .bool(true), refreshing: false)
        emitState()
    }

    private func inspect(_ providers: [ProviderID], center: SetupCenter) async {
        for provider in providers {
            let status = board.snapshot(for: provider).map { Sanitizer.status($0.status) }
            await center.inspect(provider, enabled: settings.isEnabled(provider), fetchStatus: status)
        }
    }

    private func setupCenter() -> Task<SetupCenter, Never> {
        if let task = setupCenterTask { return task }
        let tools = settings.providers.compactMap(CLITool.forProvider)
        let backend = dependencies.setupBackend
        let traceStore = dependencies.setupTraceStore
        let board = setupBoard
        let clock = dependencies.clock
        let sleep = dependencies.setupSleep
        let refresh = refreshCallback()
        let turnOn: SetupCenter.TurnOn = { [weak self] provider in await self?.turnOnForSetup(provider) }
        let changed: @Sendable () -> Void = { [weak self] in
            Task { await self?.setupChanged() }
        }
        let task = Task { @MainActor in
            SetupCenter(tools: tools, backend: backend, board: board, refresh: refresh, turnOn: turnOn,
                        changed: changed, now: clock, sleep: sleep, traceStore: traceStore)
        }
        setupCenterTask = task
        return task
    }

    private func refreshCallback() -> SetupCenter.Refresh {
        { [weak self] provider, afterSignIn in await self?.refreshForSetup(provider, afterSignIn: afterSignIn) ?? nil }
    }

    func refreshForSetup(_ provider: ProviderID, afterSignIn: Bool) async -> FetchStatus? {
        await refreshAfterCurrent(asking: [provider], signedIn: afterSignIn ? [provider] : [])
        return board.snapshot(for: provider).map { Sanitizer.status($0.status) }
    }

    /// A refresh already under way can have started before the provider was turned on.
    private func refreshAfterCurrent(asking: Set<ProviderID>, signedIn: Set<ProviderID> = []) async {
        while let inFlight { await inFlight.value }
        await startRefresh(manual: true, asking: asking, signedIn: signedIn).value
    }

    private func refreshAfterTurningOn(_ provider: ProviderID) {
        guard inFlight != nil else {
            startRefresh(manual: true, asking: [provider])
            return
        }
        let id = UUID()
        setupTasks[id] = Task {
            await self.refreshAfterCurrent(asking: [provider])
            self.setupTasks[id] = nil
        }
    }

    private func setupChanged() {
        if setupBoard.version != emittedSetupVersion { emitState() }
    }

    private var setupInput: SetupInput {
        let tools = settings.providers.compactMap(CLITool.forProvider)
        let backend = dependencies.setupBackend
        var pages: [ProviderID: URL] = [:]
        for tool in tools { pages[tool.provider] = backend.installPage(tool) }
        return SetupInput(rows: setupBoard.rows,
                          canInstall: Set(tools.filter(backend.canInstall).map(\.provider)),
                          installPages: pages, openRequest: openSetupRequest, firstRunReady: firstRunReady)
    }

    // MARK: output

    func currentState() -> StateMessage {
        let now = self.now
        var next: [ProviderID: Date] = [:]
        for provider in providers { next[provider.id] = nextRefresh(for: provider.id) }
        return StateBuilder.build(StateInput(now: now, board: board, history: history, settings: settings,
                                             nextRefresh: next, manualDebounceEnd: manualDebounceEnd(now: now),
                                             inFlight: inFlight != nil, alerts: alerts, alertsEndAt: alertsEndAt,
                                             calendar: dependencies.calendar,
                                             platform: dependencies.platform,
                                             whatsNew: WhatsNewInput(freshInstall: freshInstall, forcedUnseen: whatsNewForced),
                                             setup: setupInput,
                                             update: UpdateInput(phase: updatePhase, installedVersion: dependencies.appVersion),
                                             seasonOverride: dependencies.seasonOverride, resets: resetStates()))
    }

    private func emitState() {
        emittedSetupVersion = setupBoard.version
        emittedResets = resetStates()
        let state = currentState()
        lastStateAt = state.generatedAt
        lastManualAllowed = state.refresh.manualAllowed
        send(.state(state))
    }

    func diagnosticsReport() -> String {
        DiagnosticsReport.render(appVersion: dependencies.appVersion, system: dependencies.platform.systemName,
                                 osVersion: dependencies.osVersion, now: now,
                                 credentialFiles: dependencies.credentialFiles(),
                                 board: Sanitizer.board(board), recentLog: UsageLog.recentLines(), setup: setupReportLines())
    }

    private func setupReportLines() -> [String] {
        let tools = CLITool.allCases.filter { dependencies.platform.providers.contains($0.provider) }
        let store = dependencies.setupTraceStore
        return DiagnosticsReport.setupSection(tools: tools, lookups: store.lookups, installs: store.installs,
                                              home: FileManager.default.homeDirectoryForCurrentUser.path,
                                              windows: dependencies.platform == .windows)
    }

    private func send(_ message: OutboundMessage) {
        dependencies.sink.send(message)
    }
}
