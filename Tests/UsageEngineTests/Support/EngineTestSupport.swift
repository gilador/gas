import Foundation
import XCTest
@testable import UsageCore
@testable import UsageEngine

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { current = start }

    var now: Date { lock.lock(); defer { lock.unlock() }; return current }

    func advance(_ seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }

    var closure: @Sendable () -> Date { { [self] in self.now } }
}

final class RecordingSink: MessageSink, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [OutboundMessage] = []

    func send(_ message: OutboundMessage) {
        lock.lock(); defer { lock.unlock() }
        stored.append(message)
    }

    var messages: [OutboundMessage] { lock.lock(); defer { lock.unlock() }; return stored }

    var states: [StateMessage] {
        messages.compactMap { if case .state(let state) = $0 { return state } else { return nil } }
    }

    var notifications: [NotifyMessage] {
        messages.compactMap { if case .notify(let message) = $0 { return message } else { return nil } }
    }

    var lastState: StateMessage? { states.last }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        stored.removeAll()
    }

    /// Every message as the protocol line the UI would read.
    var lines: [String] { messages.compactMap { try? MessageCodec.line($0) } }
}

/// A provider whose next answer the test sets; counts every fetch.
final class ScriptedProvider: UsageProvider, @unchecked Sendable {
    let id: ProviderID
    private let lock = NSLock()
    private var outcome: (Date) -> FetchOutcome
    private var count = 0
    let minimumInterval: TimeInterval
    let manualMinimumInterval: TimeInterval
    let fastMinimumInterval: TimeInterval?

    init(_ id: ProviderID, minimumInterval: TimeInterval = 5 * 60 - 30, manualMinimumInterval: TimeInterval = 60,
         fastMinimumInterval: TimeInterval? = 110, outcome: @escaping (Date) -> FetchOutcome) {
        self.id = id
        self.minimumInterval = minimumInterval
        self.manualMinimumInterval = manualMinimumInterval
        self.fastMinimumInterval = fastMinimumInterval
        self.outcome = outcome
    }

    convenience init(_ id: ProviderID, clock: TestClock, limits: [(String, String, Double)], status: FetchStatus = .ok,
                     resetsAt: Date? = nil) {
        self.init(id) { _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: id, fetchedAt: clock.now,
                                                 limits: limits.map { makeLimit($0.0, $0.1, $0.2, resetsAt: resetsAt) },
                                                 status: status),
                         requestSent: true)
        }
    }

    var fetches: Int { lock.lock(); defer { lock.unlock() }; return count }

    func answer(_ outcome: @escaping (Date) -> FetchOutcome) {
        lock.lock(); defer { lock.unlock() }
        self.outcome = outcome
    }

    private func next() -> (Date) -> FetchOutcome {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return outcome
    }

    func fetch() async throws -> FetchOutcome {
        next()(Date())
    }
}

/// Holds each fetch of a provider while it is closed.
final class FetchGate: UsageProvider, @unchecked Sendable {
    private let provider: ScriptedProvider
    private let lock = NSLock()
    private var closed = false

    init(_ provider: ScriptedProvider) { self.provider = provider }

    var id: ProviderID { provider.id }
    func close() { lock.withLock { closed = true } }
    func open() { lock.withLock { closed = false } }

    func fetch() async throws -> FetchOutcome {
        while lock.withLock({ closed }) { try await Task.sleep(nanoseconds: 1_000_000) }
        return try await provider.fetch()
    }
}

func makeLimit(_ id: String, _ label: String, _ percent: Double, resetsAt: Date? = nil) -> UsageLimit {
    UsageLimit(id: id, label: label, percentUsed: percent, resetsAt: resetsAt,
               severity: Severity.from(percent: percent, warning: 80, critical: 95))
}

func okOutcome(_ provider: ProviderID, at date: Date, _ limits: [UsageLimit]) -> FetchOutcome {
    FetchOutcome(snapshot: UsageSnapshot(provider: provider, fetchedAt: date, limits: limits, status: .ok), requestSent: true)
}

func temporaryDirectory(_ name: String = #function) -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("gas-engine-tests", isDirectory: true)
        .appendingPathComponent("\(name.filter { $0.isLetter || $0.isNumber })-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

struct EngineHarness {
    let clock: TestClock
    let sink: RecordingSink
    let engine: Engine
    let folder: URL

    init(providers: [any UsageProvider], clock: TestClock = TestClock(), folder: URL = temporaryDirectory(),
         platform: EnginePlatform = .windows, setupBackend: any SetupBackend = UnsupportedSetupBackend(),
         traceStore: SetupTraceStore = SetupTraceStore(), writer: FileWriter = FileWriter(), whatsNewForced: Bool = false, updates: UpdateServices = .disabled,
         seasonOverride: SeasonOverride? = nil, resets: ResetServices = .disabled,
         configure: (inout SettingsStore) -> Void = { _ in }) {
        self.clock = clock
        self.sink = RecordingSink()
        self.folder = folder
        var settings = SettingsStore(fileURL: folder.appendingPathComponent("settings.json"), providers: platform.providers,
                                     writer: writer)
        configure(&settings)
        engine = Engine(EngineDependencies(providers: providers, store: SnapshotStore(containerURL: folder),
                                           settings: settings,
                                           alertStore: AlertStateStore(fileURL: folder.appendingPathComponent("alert_state.json"),
                                                                       writer: writer),
                                           clock: clock.closure, sink: sink, appVersion: "1.2.3", platform: platform,
                                           osVersion: "10.0.26200", calendar: utcCalendar,
                                           credentialFiles: { [CredentialFileSummary(client: "Claude Code", path: "~/.claude/.credentials.json", exists: false)] },
                                           setupBackend: setupBackend, setupTraceStore: traceStore,
                                           setupSleep: { [clock] seconds in clock.advance(seconds) },
                                           fileWriter: writer, whatsNewForced: whatsNewForced, updates: updates,
                                           seasonOverride: seasonOverride, resets: resets))
    }

    func start() async {
        await engine.start()
        await engine.waitForIdle()
    }

    func send(_ message: InboundMessage) async {
        await engine.handle(message)
        await engine.waitForIdle()
    }

    func advance(_ seconds: TimeInterval) async {
        clock.advance(seconds)
        await engine.poll()
        await engine.waitForIdle()
    }
}
