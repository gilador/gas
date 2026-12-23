import Foundation

/// One use is one whole conversation with the provider's CLI.
public protocol ResetClient: Sendable {
    func details(expectedAccountTag: String, timeout: TimeInterval) async -> [ResetItem]?
    func consume(idempotencyKey: UUID, expectedAccountTag: String, timeout: TimeInterval) async -> ResetOutcome
}

extension CodexResetClient: ResetClient {}

extension ResetOutcome {
    public var usedReset: Bool { self == .reset || self == .alreadyRedeemed }
}

/// How one attempt ended, and whether the caller has to refresh the usage data now.
public struct ResetUse: Equatable, Sendable {
    public let outcome: ResetOutcome
    public let needsRefresh: Bool

    public init(outcome: ResetOutcome, needsRefresh: Bool) {
        self.outcome = outcome
        self.needsRefresh = needsRefresh
    }
}

public enum ResetButton: Equatable, Sendable {
    case hidden, ready, checking
}

/// What one provider's resets look like now; all empty for a provider without resets.
public struct ResetState: Equatable, Sendable {
    public var countText: String?
    public var countHelp: String?
    public var rowText: String?
    public var glows: Bool
    public var button: ResetButton
    public var result: ResetResult?

    public init(countText: String? = nil, countHelp: String? = nil, rowText: String? = nil, glows: Bool = false,
                button: ResetButton = .hidden, result: ResetResult? = nil) {
        self.countText = countText
        self.countHelp = countHelp
        self.rowText = rowText
        self.glows = glows
        self.button = button
        self.result = result
    }
}

/// Decides when `Use reset` is offered, runs one attempt at a time and keeps what the UI shows about it.
public final class ResetCenter: @unchecked Sendable {
    public static let dataLimit: TimeInterval = 10 * 60
    public static let detailsRetry: TimeInterval = 10 * 60
    /// Providers whose CLI has a documented way to use a reset.
    public static let providers: Set<ProviderID> = [.openai]

    private enum Attempt {
        case running
        case ended(at: Date, account: String, undecided: Bool)
    }

    private struct Details {
        let available: Int
        let accountTag: String?
        let items: [ResetItem]

        func matches(_ resets: ResetSummary) -> Bool {
            available == resets.available && accountTag == resets.accountTag
        }
    }

    /// Stays for one opening of the menu.
    private struct Shown<Value> {
        var value: Value
        var seen = false
    }

    private struct Entry {
        var latest: ResetSummary?
        var details: Details?
        var detailsRetryAt = Date.distantPast
        var reading: Task<Void, Never>?
        var arrival: Shown<String?>?
        var attempt: Attempt?
        var result: Shown<ResetResult>?
    }

    /// Set it once, before the first call.
    public var onChange: (@Sendable () -> Void)?

    private let store: ResetAttemptStore
    private let clock: @Sendable () -> Date
    private let providers: Set<ProviderID>
    private let makeClient: @Sendable (ProviderID) async -> (any ResetClient)?
    private let lock = NSLock()
    private var entries: [ProviderID: Entry] = [:]

    /// `makeClient` answers nil when the provider's CLI is not installed.
    public init(store: ResetAttemptStore, clock: @escaping @Sendable () -> Date = { Date() },
                providers: Set<ProviderID> = ResetCenter.providers,
                makeClient: @escaping @Sendable (ProviderID) async -> (any ResetClient)?) {
        self.store = store
        self.clock = clock
        self.providers = providers
        self.makeClient = makeClient
        for provider in ProviderID.allCases {
            if let mark = store.newMark(provider) { entries[provider] = Entry(arrival: Shown(value: mark.account)) }
        }
    }

    public func state(for snapshot: UsageSnapshot) -> ResetState {
        let entry = locked { entries[snapshot.provider] } ?? Entry()
        guard let resets = snapshot.resets, resets.available > 0 else { return ResetState(result: entry.result?.value) }
        let shown = Self.merge(entry.details, into: resets)
        let button = button(entry, snapshot)
        return ResetState(countText: ResetCountText.text(for: resets.available),
                          countHelp: ResetText.badgeHelp(available: resets.available, clickable: button == .ready),
                          rowText: ResetText.row(available: resets.available, firstExpiry: shown.firstExpiry,
                                                 isNew: entry.arrival != nil),
                          glows: entry.arrival?.seen == false,
                          button: button,
                          result: entry.result?.value)
    }

    /// Call for each snapshot a refresh fetched (`UsageBoard.freshSnapshots`), never for one kept or loaded from disk.
    public func received(_ snapshot: UsageSnapshot) {
        guard snapshot.status == .ok, let resets = snapshot.resets else { return }
        update(snapshot.provider) { entry in
            entry.latest = resets
            if let arrival = entry.arrival, resets.available < 1 || arrival.value != resets.accountTag {
                entry.arrival = nil
                store.clearNewMark(snapshot.provider)
            }
            settle(&entry, snapshot, resets)
        }
        onChange?()
    }

    /// One attempt; nil when `Use reset` is not offered for this snapshot. Then nothing was sent, and the result says that it failed.
    public func use(_ snapshot: UsageSnapshot) async -> ResetUse? {
        let provider = snapshot.provider
        let begun = begin(snapshot)
        onChange?()
        guard let attempt = begun else { return nil }
        var outcome = ResetOutcome.failed
        if let key = attempt.key, let client = await makeClient(provider) {
            outcome = await client.consume(idempotencyKey: key, expectedAccountTag: attempt.accountTag,
                                           timeout: CodexResetClient.consumeTimeLimit)
        }
        let needsRefresh = end(outcome, provider, account: attempt.accountTag, hasKey: attempt.key != nil, reusedKey: attempt.reusedKey)
        onChange?()
        return ResetUse(outcome: outcome, needsRefresh: needsRefresh)
    }

    /// `use` on the data of now for the snapshot the user confirmed; also nil when the provider shows another account by now.
    public func use(confirmed: UsageSnapshot, current: UsageSnapshot?) async -> ResetUse? {
        guard let current, current.provider == confirmed.provider, let clicked = confirmed.resets, let latest = current.resets,
              let account = clicked.accountTag, latest.accountTag == account else {
            update(confirmed.provider) { refuse(&$0, confirmed.provider) }
            onChange?()
            return nil
        }
        // The lower count: a drop while the user decided must not pass for this reset later.
        let resets = ResetSummary(available: min(clicked.available, latest.available), items: clicked.items, accountTag: account)
        return await use(UsageSnapshot(provider: current.provider, fetchedAt: current.fetchedAt, limits: current.limits,
                                       status: current.status, resets: resets))
    }

    /// Asks the CLI for expiry dates when this snapshot needs them; returns when they are in or the read failed.
    public func readDetails(for snapshot: UsageSnapshot) async {
        while let reading = locked({ entries[snapshot.provider]?.reading }) { await reading.value }
        await startReading(snapshot)?.value
    }

    /// Reads the date first, then marks the reset as new; nil when it is gone by then.
    public func announce(_ arrival: ResetArrival, in snapshot: UsageSnapshot) async -> ResetNotice? {
        guard let resets = snapshot.resets else { return nil }
        // Saved before the date is read: gas can quit meanwhile, and the arrival is not noticed twice.
        store.markNew(arrival.provider, account: resets.accountTag)
        await readDetails(for: snapshot)
        let items = update(arrival.provider) { entry -> [ResetItem]? in
            if let latest = entry.latest, latest.available < 1 || latest.accountTag != resets.accountTag {
                store.clearNewMark(arrival.provider)
                return nil
            }
            store.markNew(arrival.provider, account: resets.accountTag)
            entry.arrival = Shown(value: resets.accountTag)
            return Self.merge(entry.details, into: resets).items
        }
        guard let items else { return nil }
        onChange?()
        return ResetText.notice(items.isEmpty ? arrival : ResetArrival(provider: arrival.provider, items: items))
    }

    /// Ends the glow; "New: " and a result line stay for this opening and are gone at the next one.
    public func menuOpened() {
        locked {
            for provider in entries.keys {
                guard var entry = entries[provider] else { continue }
                if entry.arrival != nil { store.clearNewMark(provider) }
                entry.arrival = Self.opened(entry.arrival)
                entry.result = Self.opened(entry.result)
                entries[provider] = entry
            }
        }
        onChange?()
    }

    private static func opened<Value>(_ shown: Shown<Value>?) -> Shown<Value>? {
        guard var shown, !shown.seen else { return nil }
        shown.seen = true
        return shown
    }

    private static func merge(_ details: Details?, into resets: ResetSummary) -> ResetSummary {
        guard resets.items.isEmpty, let details, details.matches(resets) else { return resets }
        return ResetSummary(available: resets.available, items: details.items, accountTag: resets.accountTag)
    }

    private func button(_ entry: Entry, _ snapshot: UsageSnapshot) -> ResetButton {
        guard providers.contains(snapshot.provider), let resets = snapshot.resets, resets.available > 0 else { return .hidden }
        guard entry.attempt == nil else { return .checking }
        guard snapshot.status == .ok, resets.accountTag != nil,
              abs(clock().timeIntervalSince(snapshot.fetchedAt)) < Self.dataLimit else { return .hidden }
        return .ready
    }

    private func begin(_ snapshot: UsageSnapshot) -> (key: UUID?, accountTag: String, reusedKey: Bool)? {
        update(snapshot.provider) { entry in
            guard button(entry, snapshot) == .ready, let resets = snapshot.resets, let tag = resets.accountTag else {
                refuse(&entry, snapshot.provider)
                return nil
            }
            entry.attempt = .running
            entry.result = nil
            let claim = store.claim(snapshot.provider, account: tag, available: resets.available)
            return (claim?.key, tag, claim?.reused ?? false)
        }
    }

    /// An attempt that runs or waits for new data has its own result to show.
    private func refuse(_ entry: inout Entry, _ provider: ProviderID) {
        guard entry.attempt == nil else { return }
        entry.result = Shown(value: ResetText.result(.failed, for: provider))
    }

    private func end(_ outcome: ResetOutcome, _ provider: ProviderID, account: String, hasKey: Bool, reusedKey: Bool) -> Bool {
        update(provider) { entry in
            // The key of an earlier unclear attempt outlives a failure, because that attempt may have gone through.
            let undecided = outcome == .unconfirmed || (outcome == .failed && reusedKey)
            // Without a key nothing was sent, and the store can still hold one it could not read.
            if !undecided, hasKey { store.finish(provider, account: account) }
            let needsRefresh = undecided || (outcome != .failed && outcome != .nothingToReset)
            // Data fetched while the CLI worked can still hold the count from before the reset.
            entry.attempt = needsRefresh ? .ended(at: clock(), account: account, undecided: undecided) : nil
            entry.result = Shown(value: ResetText.result(outcome, for: provider, awaitingData: needsRefresh))
            return needsRefresh
        }
    }

    private func settle(_ entry: inout Entry, _ snapshot: UsageSnapshot, _ resets: ResetSummary) {
        guard let account = resets.accountTag else { return }
        var unclear = false
        switch entry.attempt {
        case .running: return
        case .ended(let end, _, _) where snapshot.fetchedAt <= end: return
        case .ended(_, account, let undecided): unclear = undecided
        case .ended(_, _, true): entry.result = nil
        default: break
        }
        entry.attempt = nil
        if entry.result?.value == ResetText.result(.reset, for: snapshot.provider, awaitingData: true) {
            entry.result?.value = ResetText.result(.reset, for: snapshot.provider)
        }
        guard let pending = store.pendingAvailable(snapshot.provider, account: account) else { return }
        let used = resets.available < pending
        if used { store.finish(snapshot.provider, account: account) }
        if unclear { entry.result = Shown(value: ResetText.result(used ? .reset : .failed, for: snapshot.provider)) }
    }

    private func startReading(_ snapshot: UsageSnapshot) -> Task<Void, Never>? {
        let provider = snapshot.provider
        guard providers.contains(provider), snapshot.status == .ok, let resets = snapshot.resets,
              resets.available > 0, resets.items.isEmpty, let accountTag = resets.accountTag else { return nil }
        return update(provider) { entry in
            if let reading = entry.reading { return reading }
            guard entry.details?.matches(resets) != true, clock() >= entry.detailsRetryAt else { return nil }
            let task = Task { await self.read(provider, resets, accountTag) }
            entry.reading = task
            return task
        }
    }

    private func read(_ provider: ProviderID, _ resets: ResetSummary, _ accountTag: String) async {
        let items = await makeClient(provider)?.details(expectedAccountTag: accountTag,
                                                                timeout: CodexResetClient.detailsTimeLimit)
        update(provider) { entry in
            entry.reading = nil
            if let items {
                entry.details = Details(available: resets.available, accountTag: accountTag, items: items)
            } else {
                entry.detailsRetryAt = clock().addingTimeInterval(Self.detailsRetry)
            }
        }
        onChange?()
    }

    private func update<Result>(_ provider: ProviderID, _ change: (inout Entry) -> Result) -> Result {
        locked { change(&entries[provider, default: Entry()]) }
    }

    private func locked<Result>(_ body: () -> Result) -> Result {
        lock.lock(); defer { lock.unlock() }
        return body()
    }
}
