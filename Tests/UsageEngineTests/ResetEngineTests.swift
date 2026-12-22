import XCTest
@testable import UsageCore
@testable import UsageEngine

/// Stands in for the Codex CLI: no test starts a process or spends a reset.
private final class FakeResetCLI: ResetClient, @unchecked Sendable {
    private let lock = NSLock()
    private var outcome = ResetOutcome.reset
    private var items: [ResetItem]?
    private var usedKeys: [UUID] = []
    private var usedTags: [String] = []
    private var reads = 0
    private var held = false
    private var clientsMade = 0

    var keys: [UUID] { lock.withLock { usedKeys } }
    var tags: [String] { lock.withLock { usedTags } }
    var detailReads: Int { lock.withLock { reads } }
    var clients: Int { lock.withLock { clientsMade } }

    func answer(_ outcome: ResetOutcome) { lock.withLock { self.outcome = outcome } }
    func knows(_ items: [ResetItem]?) { lock.withLock { self.items = items } }
    func hold() { lock.withLock { held = true } }
    func release() { lock.withLock { held = false } }

    func client() -> any ResetClient {
        lock.withLock { clientsMade += 1 }
        return self
    }

    func details(expectedAccountTag: String, timeout: TimeInterval) async -> [ResetItem]? {
        lock.withLock {
            reads += 1
            return items
        }
    }

    func consume(idempotencyKey: UUID, expectedAccountTag: String, timeout: TimeInterval) async -> ResetOutcome {
        lock.withLock {
            usedKeys.append(idempotencyKey)
            usedTags.append(expectedAccountTag)
        }
        while lock.withLock({ held }) { try? await Task.sleep(nanoseconds: 2_000_000) }
        return lock.withLock { outcome }
    }
}

final class ResetEngineTests: XCTestCase {
    private static let tag = "feedc0de0badf00d"

    private let clock = TestClock()
    private let cli = FakeResetCLI()
    private let folder = temporaryDirectory("resets")

    private func outcome(_ available: Int?, _ provider: ProviderID = .openai, tag: String? = ResetEngineTests.tag,
                         status: FetchStatus = .ok, items: [ResetItem] = []) -> FetchOutcome {
        FetchOutcome(snapshot: UsageSnapshot(provider: provider, fetchedAt: clock.now,
                                             limits: status == .ok ? [makeLimit("session", "Session (5h)", 20)] : [], status: status,
                                             resets: available.map { ResetSummary(available: $0, items: items, accountTag: tag) }),
                     requestSent: true)
    }

    private func codex(_ available: Int?) -> ScriptedProvider {
        ScriptedProvider(.openai) { [self] _ in outcome(available) }
    }

    private func makeHarness(_ providers: [any UsageProvider], demo: ResetDemo? = nil,
                             configure: (inout SettingsStore) -> Void = { _ in }) -> EngineHarness {
        EngineHarness(providers: providers, clock: clock, folder: folder,
                      resets: ResetServices(attemptsFile: folder.appendingPathComponent(EngineBootstrap.resetAttemptsFile),
                                            makeClient: { [cli] _ in cli.client() }, demo: demo),
                      configure: configure)
    }

    private func resets(_ harness: EngineHarness, _ provider: String = "openai") -> ResetsState? {
        harness.sink.lastState?.providers.first { $0.id == provider }?.resets
    }

    private func panel(_ harness: EngineHarness) -> PanelState? {
        harness.sink.lastState?.providers.first { $0.id == "openai" }?.panel
    }

    private func eventually(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private let use = InboundMessage.useReset(provider: .openai, confirmed: true)

    // MARK: state

    func testAProviderWithACountCarriesItsResets() async {
        let harness = makeHarness([codex(1)])
        await harness.start()
        let resets = resets(harness)
        XCTAssertEqual(resets?.countText, "1")
        XCTAssertEqual(resets?.rowText, "1 reset available")
        XCTAssertEqual(resets?.isNew, false)
        XCTAssertEqual(resets?.canUse, true)
        XCTAssertEqual(resets?.working, false)
        XCTAssertNil(resets?.resultText)
        XCTAssertNil(resets?.fallbackURL)
        XCTAssertNil(resets?.fallbackText)
        XCTAssertEqual(resets?.useText, ResetText.use)
        XCTAssertEqual(resets?.checkingText, ResetText.checking)
        XCTAssertEqual(resets?.confirmTitle, ResetText.confirmationTitle(.openai))
        XCTAssertEqual(resets?.confirmDetail, ResetText.confirmationDetail(.openai))
        XCTAssertEqual(resets?.cancelText, ResetText.cancel)
        XCTAssertEqual(panel(harness)?.resetsText, "1")
        XCTAssertEqual(panel(harness)?.resetsNew, false)
    }

    func testMoreThanOneResetReadsOnePlus() async {
        let harness = makeHarness([codex(3)])
        await harness.start()
        XCTAssertEqual(resets(harness)?.countText, "1+")
        XCTAssertEqual(panel(harness)?.resetsText, "1+")
    }

    func testAProviderWithoutResetsIsSentAsBefore() async throws {
        for available in [nil, 0] {
            let harness = makeHarness([codex(available)])
            await harness.start()
            await harness.send(use)
            await harness.send(.resetsSeen(provider: .openai))
            for line in harness.sink.lines where line.contains(#""type":"state""#) {
                let state = try JSONDecoder().decode(JSONValue.self, from: Data(line.utf8))
                guard case .array(let providers)? = state["providers"] else { return XCTFail("no providers") }
                for provider in providers {
                    guard case .object(let fields) = provider, case .object(let panel)? = provider["panel"] else {
                        return XCTFail("no fields")
                    }
                    XCTAssertNil(fields["resets"])
                    XCTAssertTrue(panel.keys.allSatisfy { !$0.hasPrefix("resets") })
                }
            }
            XCTAssertEqual(cli.clients, 0)
        }
    }

    func testTheDateComesFromTheCLIAfterTheRefresh() async {
        let expiry = Date().addingTimeInterval(4 * 86_400)
        cli.knows([ResetItem(kind: nil, expiresAt: expiry)])
        let harness = makeHarness([codex(1)])
        await harness.start()
        XCTAssertEqual(resets(harness)?.rowText, ResetText.row(available: 1, firstExpiry: expiry, isNew: false))
        XCTAssertEqual(cli.detailReads, 1)
    }

    func testOnlyCurrentDataOffersTheButton() async {
        let codex = codex(1)
        let harness = makeHarness([codex])
        await harness.start()
        codex.answer { [self] _ in outcome(1, status: .error(message: "HTTP 500")) }
        await harness.advance(300)
        XCTAssertEqual(resets(harness)?.countText, "1")
        XCTAssertEqual(resets(harness)?.canUse, false)
        await harness.send(use)
        XCTAssertEqual(cli.keys, [])
    }

    func testDataOlderThanTenMinutesHidesTheButton() async {
        let first = makeHarness([codex(1)])
        await first.start()
        XCTAssertEqual(resets(first)?.canUse, true)
        clock.advance(600)
        await first.engine.handle(.menuOpened)
        XCTAssertEqual(resets(first)?.countText, "1")
        XCTAssertEqual(resets(first)?.canUse, false)
        await first.send(use)
        XCTAssertEqual(cli.keys, [])
    }

    func testOnlyAProviderWithAWayToUseAResetOffersTheButton() async {
        let claude = ScriptedProvider(.claude) { [self] _ in outcome(1, .claude) }
        let harness = makeHarness([claude])
        await harness.start()
        XCTAssertEqual(resets(harness, "claude")?.countText, "1")
        XCTAssertEqual(resets(harness, "claude")?.canUse, false)
        await harness.send(.useReset(provider: .claude, confirmed: true))
        XCTAssertEqual(cli.clients, 0)
    }

    // MARK: useReset

    func testUseResetNeedsTheConfirmation() async {
        let harness = makeHarness([codex(1)])
        await harness.start()
        await harness.send(.useReset(provider: .openai, confirmed: false))
        for confirmed in ["", #","confirmed":false"#, #","confirmed":null"#, #","confirmed":1"#, #","confirmed":"true""#,
                          #","confirmed":[true]"#, #","Confirmed":true"#] {
            let goesOn = await harness.engine.handle(line: #"{"type":"useReset","provider":"openai"\#(confirmed)}"#)
            XCTAssertTrue(goesOn)
            await harness.engine.waitForIdle()
        }
        XCTAssertEqual(cli.keys, [])
        XCTAssertEqual(resets(harness)?.canUse, true)
    }

    func testAConfirmedUseSendsOneRequestAndRefreshesAtTheRequestFloor() async {
        let codex = codex(1)
        let harness = makeHarness([codex])
        await harness.start()
        await harness.advance(10)
        await harness.send(use)
        XCTAssertEqual(cli.keys.count, 1)
        XCTAssertEqual(cli.tags, [Self.tag])
        XCTAssertEqual(resets(harness)?.resultText, "Your Codex limits were reset.")
        XCTAssertEqual(resets(harness)?.working, true)
        XCTAssertEqual(resets(harness)?.canUse, false)
        XCTAssertEqual(codex.fetches, 1)

        codex.answer { [self] _ in outcome(0) }
        await harness.advance(49)
        XCTAssertEqual(codex.fetches, 1)
        await harness.advance(1)
        XCTAssertEqual(codex.fetches, 2)
        XCTAssertNil(resets(harness)?.countText)
        XCTAssertNil(resets(harness)?.rowText)
        XCTAssertEqual(resets(harness)?.resultText, "Your Codex limits were reset.")
        XCTAssertEqual(resets(harness)?.working, false)
        XCTAssertNil(panel(harness)?.resetsText)
        XCTAssertNil(panel(harness)?.resetsNew)
        await harness.advance(60)
        XCTAssertEqual(codex.fetches, 2)
        XCTAssertEqual(cli.keys.count, 1)
    }

    func testTheRefreshAfterAUseComesAtOnceWhenTheFloorHasPassed() async {
        let codex = codex(1)
        let harness = makeHarness([codex])
        await harness.start()
        clock.advance(61)
        await harness.send(use)
        XCTAssertEqual(codex.fetches, 2)
    }

    func testTheRefreshAfterAUseWaitsForARateLimit() async {
        let codex = codex(1)
        let harness = makeHarness([codex])
        await harness.start()
        cli.hold()
        await harness.engine.handle(use)
        await eventually { self.cli.keys.count == 1 }
        codex.answer { [self] _ in outcome(nil, status: .rateLimited(until: clock.now.addingTimeInterval(900), wait: 900)) }
        clock.advance(300)
        await harness.engine.poll()
        await eventually { harness.sink.lastState?.providers.first?.status.kind == .rateLimited }
        cli.release()
        await harness.engine.waitForIdle()
        codex.answer { [self] _ in outcome(0) }
        let until = harness.sink.lastState?.providers.first?.status.until
        await harness.advance(70)
        XCTAssertEqual(codex.fetches, 2)
        await harness.advance((until?.timeIntervalSince(clock.now) ?? 0) + 1)
        XCTAssertEqual(codex.fetches, 3)
    }

    func testEachAnswerHasItsLine() async {
        for outcome in [ResetOutcome.alreadyRedeemed, .nothingToReset, .noCredit, .failed] {
            clock.advance(300)
            let harness = makeHarness([codex(1)])
            await harness.start()
            cli.answer(outcome)
            await harness.send(use)
            let expected = ResetText.result(outcome, for: .openai)
            XCTAssertEqual(resets(harness)?.resultText, expected.text)
            XCTAssertEqual(resets(harness)?.fallbackURL, expected.pageURL?.absoluteString)
            XCTAssertEqual(resets(harness)?.fallbackText, outcome == .failed ? "Open Codex" : nil)
            XCTAssertEqual(resets(harness)?.canUse, outcome == .nothingToReset || outcome == .failed, "\(outcome)")
        }
    }

    func testASecondUseWhileOneRunsIsIgnored() async {
        let harness = makeHarness([codex(2)])
        await harness.start()
        cli.hold()
        await harness.engine.handle(use)
        await harness.engine.handle(use)
        await eventually { self.resets(harness)?.working == true && self.cli.keys.count == 1 }
        XCTAssertEqual(resets(harness)?.canUse, false)
        await harness.engine.handle(use)
        cli.release()
        await harness.engine.waitForIdle()
        await harness.send(use)
        XCTAssertEqual(cli.keys.count, 1)
    }

    func testAnUnclearAnswerKeepsTheKeyForTheNextUseAlsoAfterARestart() async {
        let first = makeHarness([codex(1)])
        await first.start()
        cli.answer(.unconfirmed)
        await first.send(use)
        XCTAssertEqual(resets(first)?.resultText, "Couldn't confirm the reset. Checking your limits.")
        await first.advance(60)
        XCTAssertEqual(resets(first)?.canUse, true)
        await first.send(use)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("reset-attempts.json").path))

        clock.advance(300)
        let second = makeHarness([codex(1)])
        await second.start()
        cli.answer(.alreadyRedeemed)
        await second.send(use)
        XCTAssertEqual(cli.keys.count, 3)
        XCTAssertEqual(Set(cli.keys).count, 1)
    }

    func testAProviderThatIsOffIsNotUsed() async {
        let claude = ScriptedProvider(.claude) { [self] _ in outcome(nil, .claude) }
        let harness = makeHarness([claude, codex(1)])
        await harness.start()
        await harness.send(.setProviderEnabled(provider: .openai, enabled: false))
        await harness.send(use)
        XCTAssertEqual(cli.keys, [])
    }

    // MARK: arrivals

    func testAnArrivalSendsOneNotificationAndMarksItNew() async {
        let expiry = Date().addingTimeInterval(4 * 86_400)
        cli.knows([ResetItem(kind: nil, expiresAt: expiry)])
        let codex = codex(0)
        let harness = makeHarness([codex])
        await harness.start()
        XCTAssertEqual(harness.sink.notifications, [])
        codex.answer { [self] _ in outcome(1) }
        await harness.advance(300)
        await harness.advance(300)
        let notice = ResetText.notice(ResetArrival(provider: .openai, kind: nil, expiresAt: expiry))
        XCTAssertEqual(harness.sink.notifications, [NotifyMessage(id: "openai#reset", provider: "openai", title: notice.title,
                                                                  body: notice.body, level: .reset)])
        XCTAssertEqual(notice.title, "You just got a reset on Codex")
        XCTAssertEqual(resets(harness)?.isNew, true)
        XCTAssertEqual(resets(harness)?.rowText?.hasPrefix("New: 1 reset available"), true)
        XCTAssertEqual(panel(harness)?.resetsNew, true)
    }

    func testTheFirstCountEverSeenIsSilent() async {
        let harness = makeHarness([codex(2)])
        await harness.start()
        XCTAssertEqual(harness.sink.notifications, [])
        XCTAssertEqual(resets(harness)?.isNew, false)
    }

    func testResetsSeenEndsTheGlow() async {
        let codex = codex(0)
        let harness = makeHarness([codex])
        await harness.start()
        codex.answer { [self] _ in outcome(1) }
        await harness.advance(300)
        await harness.send(.resetsSeen(provider: .openai))
        XCTAssertEqual(resets(harness)?.isNew, false)
        XCTAssertEqual(panel(harness)?.resetsNew, false)
        XCTAssertEqual(resets(harness)?.rowText, "New: 1 reset available")
        await harness.send(.resetsSeen(provider: .openai))
        XCTAssertEqual(resets(harness)?.rowText, "1 reset available")
    }

    func testWithTheSettingOffNothingIsSentButTheCountIsRemembered() async {
        let codex = codex(0)
        let harness = makeHarness([codex]) { $0.set(SettingKey.notifyNewReset, .bool(false)) }
        await harness.start()
        codex.answer { [self] _ in outcome(1) }
        await harness.advance(300)
        XCTAssertEqual(resets(harness)?.countText, "1")
        await harness.send(.setSetting(key: "notifyNewReset", value: .bool(true)))
        await harness.advance(300)
        XCTAssertEqual(harness.sink.notifications, [])
        XCTAssertEqual(resets(harness)?.isNew, false)
        codex.answer { [self] _ in outcome(2) }
        await harness.advance(300)
        XCTAssertEqual(harness.sink.notifications.map(\.level), [.reset])
    }

    func testAnArrivalIsNotToldAgainAfterARestart() async {
        let codex = codex(0)
        let first = makeHarness([codex])
        await first.start()
        codex.answer { [self] _ in outcome(1) }
        await first.advance(300)
        clock.advance(300)
        let second = makeHarness([codex])
        await second.start()
        XCTAssertEqual(first.sink.notifications.count, 1)
        XCTAssertEqual(second.sink.notifications, [])
        XCTAssertEqual(resets(second)?.isNew, true)
    }

    func testOnlyFreshDataCounts() async {
        let codex = codex(1)
        let harness = makeHarness([codex])
        await harness.start()
        codex.answer { [self] _ in outcome(5, status: .error(message: "HTTP 500")) }
        await harness.advance(300)
        await harness.advance(300)
        XCTAssertEqual(harness.sink.notifications, [])
        codex.answer { [self] _ in outcome(1) }
        await harness.advance(300)
        XCTAssertEqual(harness.sink.notifications, [])
    }

    func testAKeptSnapshotDoesNotEndTheWaitAfterAUse() async {
        let codex = codex(1)
        let harness = makeHarness([codex])
        await harness.start()
        await harness.send(use)
        codex.answer { [self] _ in outcome(nil, status: .error(message: "HTTP 500")) }
        await harness.advance(60)
        XCTAssertEqual(codex.fetches, 2)
        XCTAssertEqual(resets(harness)?.working, true)
    }

    // MARK: privacy

    func testNoMessageOrLogCarriesTheAccountTagOrServerText() async throws {
        cli.knows([ResetItem(kind: nil, expiresAt: nil)])
        let codex = codex(0)
        let harness = makeHarness([codex])
        await harness.start()
        codex.answer { [self] _ in outcome(2, items: [ResetItem(kind: "LEAKSERVERTEXT", expiresAt: nil)]) }
        await harness.advance(300)
        for outcome in [ResetOutcome.failed, .unconfirmed] {
            cli.answer(outcome)
            await harness.send(use)
            await harness.send(.copyDiagnostics)
        }
        let lines = harness.sink.lines
        XCTAssertTrue(lines.contains { $0.contains(#""level":"reset""#) })
        XCTAssertTrue(lines.contains { $0.contains(#""type":"diagnostics""#) })
        XCTAssertTrue(lines.contains { $0.contains(#""resets":{"#) })
        for text in lines + UsageLog.recentLines() {
            XCTAssertFalse(text.contains(Self.tag), "the tag leaked into \(text.prefix(60))")
            XCTAssertFalse(text.contains("LEAKSERVERTEXT"), "server text leaked into \(text.prefix(60))")
        }
    }

    func testTheCLIGetsNoSecretFromTheEnvironment() {
        let kept = ResetServices.cliEnvironment(from: [
            "Path": "p", "SystemRoot": "s", "CODEX_HOME": "c", "HTTPS_PROXY": "1", "http_proxy": "2", "All_Proxy": "3",
            "no_proxy": "4", "OPENAI_API_KEY": "secret", "GH_TOKEN": "secret", "CLAUDE_CONFIG_DIR": "other"
        ])
        XCTAssertEqual(kept, ["Path": "p", "SystemRoot": "s", "CODEX_HOME": "c", "HTTPS_PROXY": "1", "http_proxy": "2",
                              "All_Proxy": "3", "no_proxy": "4"])
    }

    // MARK: demo

    func testTheDemoShowsANewResetAndSpendsOnlyItsOwn() async {
        let codex = codex(nil)
        let harness = makeHarness([codex], demo: ResetDemo(count: 2, delay: 0))
        await harness.start()
        XCTAssertEqual(resets(harness)?.countText, "1+")
        XCTAssertEqual(resets(harness)?.isNew, true)
        XCTAssertEqual(resets(harness)?.canUse, true)
        XCTAssertEqual(resets(harness)?.rowText, ResetText.row(available: 2, firstExpiry: Date().addingTimeInterval(4 * 86_400),
                                                              isNew: true))
        await harness.send(use)
        XCTAssertEqual(resets(harness)?.resultText, "Your Codex limits were reset.")
        await harness.advance(60)
        XCTAssertEqual(resets(harness)?.countText, "1")
        XCTAssertEqual(resets(harness)?.canUse, true)
        XCTAssertEqual(cli.clients, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("reset-attempts.json").path))
    }

    func testTheDemoIsOnlyInDebugBuilds() {
        for (value, isDebug) in [("2", true), ("", true), ("2", false)] {
            let services = EngineBootstrap.resetServices(options: EngineOptions(stateDirectory: folder, appVersion: "1", demo: false),
                                                         folder: folder, environment: ["GAS_DEBUG_RESETS": value],
                                                         backend: UnsupportedSetupBackend(), isDebug: isDebug)
            XCTAssertEqual(services.demo != nil, isDebug)
            XCTAssertEqual(services.attemptsFile == nil, isDebug)
        }
    }

    func testDemoModeNeverStartsTheRealCLI() async {
        for environment in [[:], ["GAS_DEBUG_RESETS": "2"]] {
            let services = EngineBootstrap.resetServices(options: EngineOptions(stateDirectory: folder, appVersion: "1", demo: true),
                                                         folder: folder, environment: environment,
                                                         backend: DemoSetupBackend(), isDebug: true)
            let client = await services.makeClient(.openai)
            XCTAssertNil(client)
            XCTAssertNil(services.attemptsFile)
            XCTAssertEqual(services.demo != nil, !environment.isEmpty)
        }
    }

    // MARK: protocol

    func testTheCommandsDecodeAndEncode() {
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"useReset","provider":"openai","confirmed":true}"#), use)
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"useReset","provider":"openai"}"#),
                       .useReset(provider: .openai, confirmed: false))
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"resetsSeen","provider":"openai"}"#), .resetsSeen(provider: .openai))
        for message in [use, .useReset(provider: .claude, confirmed: false), .resetsSeen(provider: .openai)] {
            XCTAssertEqual(MessageCodec.decodeInbound(MessageCodec.encodeInbound(message)), message)
        }
        for line in [#"{"type":"useReset","confirmed":true}"#, #"{"type":"useReset","provider":"gemini","confirmed":true}"#,
                     #"{"type":"resetsSeen"}"#] {
            XCTAssertNil(MessageCodec.decodeInbound(line), line)
        }
    }
}
