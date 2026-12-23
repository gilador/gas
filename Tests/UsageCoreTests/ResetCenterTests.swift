import XCTest
@testable import UsageCore

private final class FakeCLI: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1_800_000_000)
    private var consumed: [(key: UUID, tag: String)] = []
    private var readTags: [String] = []
    private var made = 0
    private var outcomes: [ResetOutcome] = []
    private var detailsAnswer: [ResetItem]?
    private var isInstalled = true
    private var gate: CheckedContinuation<Void, Never>?
    private var isHeld = false

    var now: Date { lock.withLock { date } }
    var keys: [UUID] { lock.withLock { consumed.map(\.key) } }
    var tags: [String] { lock.withLock { consumed.map(\.tag) } }
    var readCount: Int { detailTags.count }
    var detailTags: [String] { lock.withLock { readTags } }
    var madeCount: Int { lock.withLock { made } }

    func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
    func answer(_ outcome: ResetOutcome...) { lock.withLock { outcomes += outcome } }
    func answerDetails(_ items: [ResetItem]?) { lock.withLock { detailsAnswer = items } }
    func uninstall() { lock.withLock { isInstalled = false } }
    func hold() { lock.withLock { isHeld = true } }

    func release() {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            isHeld = false
            defer { gate = nil }
            return gate
        }
        waiting?.resume()
    }

    func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<2000 where !condition() { try? await Task.sleep(nanoseconds: 1_000_000) }
    }

    func client() -> (any ResetClient)? {
        lock.withLock {
            made += 1
            return isInstalled ? Client(cli: self) : nil
        }
    }

    private func pass() async {
        await withCheckedContinuation { continuation in
            let free = lock.withLock { () -> Bool in
                if isHeld { gate = continuation }
                return !isHeld
            }
            if free { continuation.resume() }
        }
    }

    private struct Client: ResetClient {
        let cli: FakeCLI

        func details(expectedAccountTag: String, timeout: TimeInterval) async -> [ResetItem]? {
            cli.lock.withLock { cli.readTags.append(expectedAccountTag) }
            await cli.pass()
            return cli.lock.withLock { cli.detailsAnswer }
        }

        func consume(idempotencyKey: UUID, expectedAccountTag: String, timeout: TimeInterval) async -> ResetOutcome {
            cli.lock.withLock { cli.consumed.append((idempotencyKey, expectedAccountTag)) }
            await cli.pass()
            return cli.lock.withLock { cli.outcomes.isEmpty ? .failed : cli.outcomes.removeFirst() }
        }
    }
}

final class ResetCenterTests: XCTestCase {
    private let cli = FakeCLI()
    private let store = ResetAttemptStore(fileURL: nil)
    private lazy var center = makeCenter(store)

    private func makeCenter(_ store: ResetAttemptStore) -> ResetCenter {
        ResetCenter(store: store, clock: { [cli] in cli.now }, makeClient: { [cli] _ in cli.client() })
    }

    private func snapshot(_ available: Int?, provider: ProviderID = .openai, tag: String? = "a", age: TimeInterval = 0,
                          status: FetchStatus = .ok, items: [ResetItem] = []) -> UsageSnapshot {
        UsageSnapshot(provider: provider, fetchedAt: cli.now.addingTimeInterval(-age), limits: [], status: status,
                      resets: available.map { ResetSummary(available: $0, items: items, accountTag: tag) })
    }

    /// A fetch that ended after everything so far.
    @discardableResult
    private func fresh(_ available: Int?, tag: String? = "a", in other: ResetCenter? = nil) -> UsageSnapshot {
        cli.advance(1)
        let reading = snapshot(available, tag: tag)
        (other ?? center).received(reading)
        return reading
    }

    private func button(_ snapshot: UsageSnapshot) -> ResetButton { center.state(for: snapshot).button }

    // MARK: offering

    func testOfferedOnlyOnCurrentDataWithAnAccount() {
        XCTAssertEqual(button(snapshot(1)), .ready)
        XCTAssertEqual(button(snapshot(1, age: 599)), .ready)
        XCTAssertEqual(button(snapshot(1, age: 600)), .hidden)
        XCTAssertEqual(button(snapshot(1, age: -3600)), .hidden)
        XCTAssertEqual(button(snapshot(0)), .hidden)
        XCTAssertEqual(button(snapshot(nil)), .hidden)
        XCTAssertEqual(button(snapshot(1, tag: nil)), .hidden)
        XCTAssertEqual(button(snapshot(1, status: .stale(reason: "offline"))), .hidden)
        XCTAssertEqual(button(snapshot(1, provider: .claude)), .hidden)
    }

    func testAProviderWithoutResetsHasAnEmptyState() {
        XCTAssertEqual(center.state(for: snapshot(nil)), ResetState())
        XCTAssertEqual(center.state(for: snapshot(0)), ResetState())
    }

    func testAStaleSnapshotStillShowsItsCount() {
        let state = center.state(for: snapshot(2, tag: nil, age: 5000, status: .stale(reason: "offline")))
        XCTAssertEqual(state.countText, "1+")
        XCTAssertEqual(state.rowText, "1+ resets available")
        XCTAssertEqual(state.countHelp, "More than 1 reset is available")
        XCTAssertEqual(center.state(for: snapshot(1, tag: nil)).countHelp, "1 reset is available")
    }

    func testTheCountSaysItCanBeClickedOnlyWhileAResetIsOffered() async {
        let reading = snapshot(1)
        XCTAssertEqual(center.state(for: reading).countHelp, "1 reset is available. Click to use it.")
        XCTAssertEqual(center.state(for: snapshot(2)).countHelp, "More than 1 reset is available. Click to use it.")
        XCTAssertEqual(center.state(for: snapshot(1, age: 600)).countHelp, "1 reset is available")
        cli.answer(.reset)
        _ = await center.use(reading)
        XCTAssertEqual(button(reading), .checking)
        XCTAssertEqual(center.state(for: reading).countHelp, "1 reset is available")
    }

    func testUseSendsNothingWhenNotOffered() async {
        for reading in [snapshot(0), snapshot(1, age: 601), snapshot(1, tag: nil), snapshot(1, status: .needsSignIn),
                        snapshot(1, provider: .claude)] {
            let outcome = await center.use(reading)
            XCTAssertNil(outcome)
        }
        XCTAssertEqual(cli.madeCount, 0)
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
    }

    // MARK: the confirmed snapshot

    func testAnotherAccountAfterTheConfirmationSendsNothingAndSaysSo() async {
        for other in [snapshot(1, tag: "b"), snapshot(1, tag: nil), snapshot(nil), snapshot(1, provider: .claude), nil] {
            center = makeCenter(store)
            let clicked = fresh(1)
            let use = await center.use(confirmed: clicked, current: other)
            XCTAssertNil(use)
            XCTAssertEqual(button(clicked), .ready)
            XCTAssertEqual(center.state(for: clicked).result, ResetText.result(.failed, for: .openai))
        }
        XCTAssertEqual(cli.madeCount, 0)
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
    }

    func testASlowConfirmationUsesTheDataOfNow() async {
        cli.answer(.reset)
        let clicked = fresh(1)
        cli.advance(11 * 60)
        let use = await center.use(confirmed: clicked, current: fresh(1))
        XCTAssertEqual(use, ResetUse(outcome: .reset, needsRefresh: true))
        XCTAssertEqual(cli.keys.count, 1)
    }

    func testAConfirmationOnDataThatIsNotCurrentAnyMoreSendsNothingAndSaysSo() async {
        for current in [snapshot(1, status: .needsSignIn), snapshot(1, status: .stale(reason: "offline")),
                        snapshot(1, age: 600), snapshot(0)] {
            center = makeCenter(store)
            let changes = Counter()
            center.onChange = { changes.add() }
            let use = await center.use(confirmed: snapshot(1), current: current)
            XCTAssertNil(use)
            XCTAssertEqual(center.state(for: current).result, ResetText.result(.failed, for: .openai))
            XCTAssertEqual(changes.value, 1)
        }
        XCTAssertEqual(cli.madeCount, 0)
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
    }

    func testAConfirmationDuringOrAfterAnAttemptKeepsWhatTheAttemptShows() async {
        cli.answer(.reset)
        cli.hold()
        let clicked = fresh(2)
        let first = Task { await center.use(confirmed: clicked, current: clicked) }
        await cli.waitUntil { cli.keys.count == 1 }
        for current in [clicked, nil] {
            let second = await center.use(confirmed: clicked, current: current)
            XCTAssertNil(second)
            XCTAssertNil(center.state(for: clicked).result)
        }
        cli.release()
        _ = await first.value
        let third = await center.use(confirmed: clicked, current: clicked)
        XCTAssertNil(third)
        XCTAssertEqual(center.state(for: clicked).result, ResetText.result(.reset, for: .openai, awaitingData: true))
        XCTAssertEqual(cli.keys.count, 1)
    }

    func testTheSameAccountAfterTheConfirmationIsUsedOnce() async {
        cli.answer(.reset)
        let clicked = fresh(2)
        let use = await center.use(confirmed: clicked, current: fresh(2))
        XCTAssertEqual(use, ResetUse(outcome: .reset, needsRefresh: true))
        XCTAssertEqual(cli.tags, ["a"])
    }

    func testACountThatFellDuringTheConfirmationDoesNotConfirmAnUnclearReset() async {
        cli.answer(.unconfirmed)
        let clicked = fresh(2)
        _ = await center.use(confirmed: clicked, current: fresh(1))
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 1)
        XCTAssertEqual(center.state(for: fresh(1)).result, ResetText.result(.failed, for: .openai))
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 1)
    }

    // MARK: one attempt

    func testOneClickSendsOneConsumeAndASecondClickIsIgnored() async {
        cli.answer(.reset)
        cli.hold()
        let reading = fresh(1)
        let first = Task { await center.use(reading) }
        await cli.waitUntil { cli.keys.count == 1 }
        XCTAssertEqual(button(reading), .checking)
        let second = await center.use(reading)
        XCTAssertNil(second)
        cli.release()
        let outcome = await first.value
        XCTAssertEqual(outcome, ResetUse(outcome: .reset, needsRefresh: true))
        XCTAssertEqual(cli.keys.count, 1)
        XCTAssertEqual(cli.tags, ["a"])
        let third = await center.use(reading)
        XCTAssertNil(third)
        XCTAssertEqual(cli.keys.count, 1)
    }

    func testTheButtonWaitsForDataFetchedAfterTheOutcome() async {
        cli.answer(.reset)
        cli.hold()
        let reading = fresh(2)
        let attempt = Task { await center.use(reading) }
        await cli.waitUntil { cli.keys.count == 1 }
        let during = fresh(2)
        XCTAssertEqual(button(during), .checking)
        cli.advance(1)
        cli.release()
        _ = await attempt.value
        center.received(during)
        XCTAssertEqual(button(during), .checking)
        XCTAssertEqual(button(fresh(1)), .ready)
    }

    func testDataWithoutACountKeepsWaiting() async {
        cli.answer(.reset)
        _ = await center.use(fresh(1))
        fresh(nil)
        XCTAssertEqual(button(snapshot(1)), .checking)
    }

    func testDefiniteAnswersForgetTheKey() async {
        for outcome in [ResetOutcome.reset, .alreadyRedeemed, .nothingToReset, .noCredit, .failed] {
            cli.answer(outcome)
            let reading = fresh(1)
            _ = await center.use(reading)
            XCTAssertNil(store.pendingAvailable(.openai, account: "a"), "\(outcome)")
            XCTAssertEqual(center.state(for: reading).result, ResetText.result(outcome, for: .openai, awaitingData: true))
        }
        XCTAssertEqual(Set(cli.keys).count, 5)
    }

    func testAMissingCLIIsAFailureAndLeavesNoKey() async {
        cli.uninstall()
        let reading = fresh(1)
        let outcome = await center.use(reading)
        XCTAssertEqual(outcome, ResetUse(outcome: .failed, needsRefresh: false))
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
        XCTAssertEqual(center.state(for: reading).result?.pageURL, ResetText.codexUsagePage)
    }

    func testAKeyThatCannotBeSavedSendsNothing() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        center = makeCenter(ResetAttemptStore(fileURL: file.appendingPathComponent("attempts.json")))
        let reading = fresh(1)
        let outcome = await center.use(reading)
        XCTAssertEqual(outcome, ResetUse(outcome: .failed, needsRefresh: false))
        XCTAssertEqual(button(reading), .ready)
        XCTAssertEqual(cli.madeCount, 0)
        XCTAssertEqual(center.state(for: reading).result, ResetText.result(.failed, for: .openai))
    }

    func testAKeyFileThatIsLockedForAWhileNeverLosesItsKey() async throws {
        for failures in 0...12 {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            let key = try XCTUnwrap(ResetAttemptStore(fileURL: file).claim(.openai, account: "a", available: 1)?.key)
            center = makeCenter(ResetAttemptStore(fileURL: file, read: FileAccess(failures: failures).read))
            let before = cli.keys.count
            cli.answer(.failed)
            let use = await center.use(snapshot(1))
            XCTAssertEqual(use?.outcome, .failed)
            XCTAssertTrue(cli.keys[before...].allSatisfy { $0 == key }, "\(failures)")
            XCTAssertEqual(ResetAttemptStore(fileURL: file).claim(.openai, account: "a", available: 1)?.key, key, "\(failures)")
        }
    }

    func testOnlyAnAnswerThatChangedNothingFreesTheButtonAtOnce() async {
        let expected: [(ResetOutcome, refresh: Bool)] = [(.reset, true), (.alreadyRedeemed, true), (.nothingToReset, false),
                                                         (.noCredit, true), (.failed, false), (.unconfirmed, true)]
        for (outcome, refresh) in expected {
            cli.answer(outcome)
            let reading = fresh(1)
            let use = await center.use(reading)
            XCTAssertEqual(use, ResetUse(outcome: outcome, needsRefresh: refresh))
            XCTAssertEqual(button(reading), refresh ? .checking : .ready, "\(outcome)")
            XCTAssertEqual(center.state(for: reading).result, ResetText.result(outcome, for: .openai, awaitingData: true))
        }
    }

    func testAFreedButtonSendsANewKey() async {
        cli.answer(.nothingToReset, .reset)
        let reading = fresh(1)
        _ = await center.use(reading)
        _ = await center.use(reading)
        XCTAssertEqual(Set(cli.keys).count, 2)
    }

    func testAFailureWithAnEarlierKeyLetsTheFreshCountDecide() async {
        for (after, verdict) in [(0, ResetOutcome.reset), (1, .failed)] {
            let store = ResetAttemptStore(fileURL: nil)
            _ = store.claim(.openai, account: "a", available: 1)
            center = makeCenter(store)
            cli.answer(.failed)
            let reading = fresh(1)
            let use = await center.use(reading)
            XCTAssertEqual(use, ResetUse(outcome: .failed, needsRefresh: true))
            XCTAssertEqual(button(reading), .checking)
            XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 1)
            XCTAssertEqual(center.state(for: fresh(after)).result, ResetText.result(verdict, for: .openai))
            XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), after == 0 ? nil : 1)
        }
    }

    func testOutcomesThatUsedAReset() {
        let all: [ResetOutcome] = [.reset, .alreadyRedeemed, .nothingToReset, .noCredit, .unconfirmed, .failed]
        XCTAssertEqual(all.filter(\.usedReset), [.reset, .alreadyRedeemed])
    }

    // MARK: the result line while new data is awaited

    private var waiting: ResetResult { ResetText.result(.reset, for: .openai, awaitingData: true) }
    private var done: ResetResult { ResetText.result(.reset, for: .openai) }

    func testASuccessSaysTheNumbersAreComingUntilNewDataArrives() async {
        for outcome in [ResetOutcome.reset, .alreadyRedeemed] {
            cli.answer(outcome)
            cli.hold()
            let reading = fresh(2)
            let sent = cli.keys.count
            let attempt = Task { await center.use(reading) }
            await cli.waitUntil { cli.keys.count > sent }
            let during = fresh(2)
            cli.advance(1)
            cli.release()
            _ = await attempt.value
            XCTAssertEqual(center.state(for: during).result, waiting, "\(outcome)")
            center.received(during)
            XCTAssertEqual(center.state(for: during).result, waiting, "\(outcome)")
            XCTAssertEqual(center.state(for: fresh(1)).result, done, "\(outcome)")
        }
    }

    func testAResultOpenedWhileItWaitsLeavesAtTheNextOpening() async {
        cli.answer(.reset)
        let reading = fresh(2)
        _ = await center.use(reading)
        center.menuOpened()
        XCTAssertEqual(center.state(for: reading).result, waiting)
        let after = fresh(1)
        XCTAssertEqual(center.state(for: after).result, done)
        center.menuOpened()
        XCTAssertNil(center.state(for: after).result)
    }

    func testAResultOpenedAfterTheDataArrivedStaysForThatOpening() async {
        cli.answer(.reset)
        _ = await center.use(fresh(2))
        let after = fresh(1)
        center.menuOpened()
        XCTAssertEqual(center.state(for: after).result, done)
        center.menuOpened()
        XCTAssertNil(center.state(for: after).result)
    }

    func testNewDataDoesNotBringBackAResultThatLeft() async {
        cli.answer(.reset)
        let reading = fresh(2)
        _ = await center.use(reading)
        center.menuOpened()
        center.menuOpened()
        XCTAssertNil(center.state(for: fresh(1)).result)
    }

    func testAnotherAccountsDataEndsTheWaitingText() async {
        cli.answer(.reset)
        _ = await center.use(fresh(2))
        XCTAssertEqual(center.state(for: fresh(1, tag: "b")).result, done)
    }

    func testNoCreditKeepsItsTextWhenNewDataArrives() async {
        cli.answer(.noCredit)
        _ = await center.use(fresh(1))
        XCTAssertEqual(center.state(for: fresh(0)).result, ResetText.result(.noCredit, for: .openai))
    }

    // MARK: an unclear answer

    func testAnUnclearAnswerKeepsTheKeyAndTheNextClickReusesIt() async {
        cli.answer(.unconfirmed, .failed, .alreadyRedeemed)
        _ = await center.use(fresh(2))
        XCTAssertEqual(center.state(for: snapshot(2)).result, ResetText.result(.unconfirmed, for: .openai))
        let same = fresh(2)
        XCTAssertEqual(center.state(for: same).result, ResetText.result(.failed, for: .openai))
        XCTAssertEqual(button(same), .ready)
        _ = await center.use(same)
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
        _ = await center.use(fresh(2))
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
        XCTAssertEqual(cli.keys.count, 3)
        XCTAssertEqual(Set(cli.keys).count, 1)
    }

    func testALowerFreshCountConfirmsAnUnclearReset() async {
        cli.answer(.unconfirmed)
        _ = await center.use(fresh(1))
        let after = fresh(0)
        XCTAssertEqual(center.state(for: after).result, ResetText.result(.reset, for: .openai))
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
    }

    func testAFetchDuringAnAttemptNeitherSettlesNorForgetsTheKey() async {
        cli.answer(.unconfirmed)
        cli.hold()
        let reading = fresh(1)
        let attempt = Task { await center.use(reading) }
        await cli.waitUntil { cli.keys.count == 1 }
        fresh(0)
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 1)
        cli.advance(1)
        cli.release()
        _ = await attempt.value
        XCTAssertEqual(center.state(for: fresh(0)).result, ResetText.result(.reset, for: .openai))
    }

    func testAnotherAccountsCountDecidesNothing() async {
        cli.answer(.unconfirmed)
        _ = await center.use(fresh(2))
        let other = fresh(1, tag: "b")
        XCTAssertNil(center.state(for: other).result)
        XCTAssertEqual(button(other), .ready)
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
        fresh(1, tag: "b")
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
    }

    func testClickingOnAnotherAccountNeverTouchesTheFirstOnesKey() async {
        for answer in [ResetOutcome.unconfirmed, .failed] {
            let store = ResetAttemptStore(fileURL: nil)
            center = makeCenter(store)
            let before = cli.keys.count
            cli.answer(.unconfirmed, .unconfirmed, answer, .unconfirmed)
            _ = await center.use(fresh(2))
            _ = await center.use(fresh(1, tag: "b"))
            fresh(1, tag: "b")
            _ = await center.use(fresh(1, tag: "b"))
            let unchanged = fresh(1, tag: "b")
            XCTAssertEqual(center.state(for: unchanged).result, ResetText.result(.failed, for: .openai))
            XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
            XCTAssertEqual(store.pendingAvailable(.openai, account: "b"), 1)
            _ = await center.use(fresh(2))
            let keys = Array(cli.keys[before...])
            XCTAssertNotEqual(keys[0], keys[1])
            XCTAssertEqual(keys[1], keys[2])
            XCTAssertEqual(keys[3], keys[0], "back on the first account")
        }
    }

    func testAFailureOnAnotherAccountIsNotJudgedByTheFirstOnesKey() async {
        cli.answer(.unconfirmed, .failed)
        _ = await center.use(fresh(2))
        let other = fresh(1, tag: "b")
        let use = await center.use(other)
        XCTAssertEqual(use, ResetUse(outcome: .failed, needsRefresh: false))
        XCTAssertEqual(center.state(for: fresh(1, tag: "b")).result, ResetText.result(.failed, for: .openai))
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
        XCTAssertNil(store.pendingAvailable(.openai, account: "b"))
    }

    func testADefiniteAnswerOnAnotherAccountLeavesTheFirstOnesKey() async {
        for answer in [ResetOutcome.reset, .alreadyRedeemed, .nothingToReset, .noCredit] {
            let store = ResetAttemptStore(fileURL: nil)
            center = makeCenter(store)
            cli.answer(.unconfirmed, answer)
            _ = await center.use(fresh(2))
            _ = await center.use(fresh(1, tag: "b"))
            fresh(0, tag: "b")
            XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2, "\(answer)")
        }
    }

    func testAfterARestartAnotherAccountsLowerCountSettlesNothing() {
        _ = store.claim(.openai, account: "a", available: 2)
        fresh(1, tag: "b")
        fresh(0, tag: nil)
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
        fresh(1)
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
    }

    func testDataWithoutAnAccountKeepsAnUnclearAttemptWaiting() async {
        cli.answer(.unconfirmed)
        _ = await center.use(fresh(1))
        fresh(0, tag: nil)
        XCTAssertEqual(button(snapshot(1)), .checking)
        XCTAssertEqual(center.state(for: fresh(0)).result, ResetText.result(.reset, for: .openai))
    }

    func testAfterARestartTheFreshCountSettlesAPendingKey() {
        _ = store.claim(.openai, account: "a", available: 2)
        fresh(2)
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
        let lower = fresh(1)
        XCTAssertNil(store.pendingAvailable(.openai, account: "a"))
        XCTAssertNil(center.state(for: lower).result)
    }

    func testAFailedFetchSettlesNothing() {
        _ = store.claim(.openai, account: "a", available: 2)
        center.received(snapshot(1, status: .stale(reason: "offline")))
        XCTAssertEqual(store.pendingAvailable(.openai, account: "a"), 2)
    }

    // MARK: details

    private func items(_ days: Double) -> [ResetItem] {
        [ResetItem(kind: nil, expiresAt: Date().addingTimeInterval(days * 86400))]
    }

    func testDetailsAreReadOncePerCount() async {
        cli.answerDetails(items(4))
        let one = fresh(1)
        XCTAssertEqual(center.state(for: one).rowText, "1 reset available")
        await center.readDetails(for: one)
        XCTAssertEqual(center.state(for: one).rowText,
                       ResetText.row(available: 1, firstExpiry: items(4)[0].expiresAt, isNew: false))
        await center.readDetails(for: fresh(1))
        XCTAssertEqual(cli.readCount, 1)
        let two = fresh(2)
        XCTAssertEqual(center.state(for: two).rowText, "1+ resets available")
        await center.readDetails(for: two)
        XCTAssertEqual(cli.readCount, 2)
    }

    func testDetailsOfAnotherAccountAreNotShown() async {
        cli.answerDetails(items(4))
        await center.readDetails(for: fresh(1))
        let other = fresh(1, tag: "b")
        XCTAssertEqual(center.state(for: other).rowText, "1 reset available")
        await center.readDetails(for: other)
        XCTAssertEqual(cli.detailTags, ["a", "b"])
    }

    func testAFailedReadWaitsTenMinutes() async {
        await center.readDetails(for: fresh(1))
        cli.advance(590)
        await center.readDetails(for: fresh(1))
        XCTAssertEqual(cli.readCount, 1)
        cli.advance(10)
        await center.readDetails(for: fresh(1))
        XCTAssertEqual(cli.readCount, 2)
    }

    func testNothingToReadStartsNoCLI() async {
        await center.readDetails(for: fresh(0))
        await center.readDetails(for: fresh(nil))
        await center.readDetails(for: snapshot(1, status: .stale(reason: "offline")))
        await center.readDetails(for: snapshot(1, provider: .claude))
        await center.readDetails(for: snapshot(1, tag: nil))
        await center.readDetails(for: snapshot(1, items: items(4)))
        XCTAssertEqual(cli.madeCount, 0)
    }

    // MARK: arrivals

    private let arrival = ResetArrival(provider: .openai, kind: nil, expiresAt: nil)

    func testAnArrivalWaitsForTheDateThenGlowsUntilTheMenuOpens() async {
        cli.answerDetails(items(4))
        cli.hold()
        let reading = fresh(1)
        let announced = Task { await center.announce(arrival, in: reading) }
        await cli.waitUntil { cli.readCount == 1 }
        XCTAssertFalse(center.state(for: reading).glows)
        cli.release()
        let notice = await announced.value
        XCTAssertTrue(notice?.body.contains("Use by ") == true)
        XCTAssertTrue(center.state(for: reading).glows)
        XCTAssertTrue(center.state(for: reading).rowText?.hasPrefix("New: 1 reset available · use by ") == true)

        center.menuOpened()
        XCTAssertFalse(center.state(for: reading).glows)
        XCTAssertTrue(center.state(for: reading).rowText?.hasPrefix("New: ") == true)
        center.menuOpened()
        XCTAssertTrue(center.state(for: reading).rowText?.hasPrefix("1 reset") == true)
    }

    func testAnArrivalWithoutADateIsStillAnnounced() async {
        let reading = fresh(1)
        let notice = await center.announce(arrival, in: reading)
        XCTAssertEqual(notice, ResetText.notice(arrival))
        XCTAssertTrue(center.state(for: reading).glows)
    }

    func testAnArrivalThatIsGoneByThenIsNotAnnounced() async {
        cli.hold()
        let reading = fresh(1)
        let announced = Task { await center.announce(arrival, in: reading) }
        await cli.waitUntil { cli.readCount == 1 }
        fresh(0)
        cli.release()
        let notice = await announced.value
        XCTAssertNil(notice)
        XCTAssertFalse(center.state(for: snapshot(1)).glows)
    }

    func testTheGlowEndsWithTheResetOrTheAccount() async {
        _ = await center.announce(arrival, in: fresh(1))
        fresh(0)
        XCTAssertFalse(center.state(for: fresh(1)).glows)
        _ = await center.announce(arrival, in: fresh(1))
        XCTAssertFalse(center.state(for: fresh(1, tag: "b")).glows)
    }

    private func withRestarts(_ body: (() -> ResetCenter) async -> Void) async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reset-attempts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        await body { makeCenter(ResetAttemptStore(fileURL: url)) }
    }

    func testTheNewMarkSurvivesARestartUntilTheMenuOpens() async {
        await withRestarts { restart in
            let first = restart()
            _ = await first.announce(arrival, in: fresh(1, in: first))
            let second = restart()
            for reading in [snapshot(1, tag: nil), fresh(1, in: second)] {
                XCTAssertTrue(second.state(for: reading).glows)
                XCTAssertEqual(second.state(for: reading).rowText, "New: 1 reset available")
            }
            second.menuOpened()
            XCTAssertEqual(second.state(for: snapshot(1)).rowText, "New: 1 reset available")
            let third = restart()
            XCTAssertFalse(third.state(for: fresh(1, in: third)).glows)
            XCTAssertEqual(third.state(for: snapshot(1)).rowText, "1 reset available")
        }
    }

    func testAMarkThatEndedDoesNotComeBackAfterARestart() async {
        for (count, tag) in [(0, "a"), (1, "b")] {
            await withRestarts { restart in
                let first = restart()
                _ = await first.announce(arrival, in: fresh(1, in: first))
                let second = restart()
                fresh(count, tag: tag, in: second)
                XCTAssertFalse(restart().state(for: snapshot(1)).glows)
            }
        }
    }

    func testQuittingWhileTheDateIsReadKeepsTheMark() async {
        await withRestarts { restart in
            let first = restart()
            cli.hold()
            let reading = fresh(1, in: first)
            let announced = Task { await first.announce(arrival, in: reading) }
            await cli.waitUntil { cli.readCount == 1 }
            XCTAssertTrue(restart().state(for: reading).glows)
            fresh(0, in: first)
            cli.release()
            _ = await announced.value
            XCTAssertFalse(restart().state(for: reading).glows)
        }
    }

    func testAResultIsShownForOneMenuOpening() async {
        cli.answer(.nothingToReset)
        let reading = fresh(1)
        _ = await center.use(reading)
        center.menuOpened()
        XCTAssertNotNil(center.state(for: reading).result)
        center.menuOpened()
        XCTAssertNil(center.state(for: reading).result)
    }

    func testChangesAreReported() async {
        let changes = Counter()
        center.onChange = { changes.add() }
        cli.answer(.reset)
        _ = await center.use(fresh(1))
        XCTAssertGreaterThanOrEqual(changes.value, 2)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}
