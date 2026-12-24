import XCTest
@testable import UsageCore
@testable import UsageEngine

final class EngineTests: XCTestCase {
    private func provider(_ id: ProviderID, _ clock: TestClock, percent: Double = 20, resetsAt: Date? = nil,
                          minimumInterval: TimeInterval = 5 * 60 - 30) -> ScriptedProvider {
        ScriptedProvider(id, minimumInterval: minimumInterval) { _ in
            okOutcome(id, at: clock.now, [makeLimit("session", "Session (5h)", percent, resetsAt: resetsAt)])
        }
    }

    func testStartSaysHelloThenStateAndFetchesOnce() async {
        let clock = TestClock()
        let claude = provider(.claude, clock)
        let openai = provider(.openai, clock)
        let harness = EngineHarness(providers: [claude, openai], clock: clock)
        await harness.start()
        guard case .hello(let hello)? = harness.sink.messages.first else { return XCTFail("no hello first") }
        XCTAssertEqual(hello.protocol, 1)
        XCTAssertEqual(hello.engineVersion, "1.2.3")
        XCTAssertEqual(claude.fetches, 1)
        XCTAssertEqual(openai.fetches, 1)
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude", "openai"])
        XCTAssertEqual(harness.sink.lastState?.refresh.inFlight, false)
    }

    func testTheBoardAndHistoryAreSavedAndReadAtStart() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock, percent: 33)], clock: clock)
        await harness.start()
        let again = EngineHarness(providers: [provider(.claude, clock, percent: 50)], clock: clock, folder: harness.folder)
        await again.engine.start()
        XCTAssertEqual(again.sink.states.first?.providers.first?.limits.first?.percentUsed, 33)
    }

    func testTheTickRefreshesEveryFiveMinutes() async {
        let clock = TestClock()
        let claude = provider(.claude, clock)
        let harness = EngineHarness(providers: [claude], clock: clock)
        await harness.start()
        await harness.advance(299)
        XCTAssertEqual(claude.fetches, 1)
        await harness.advance(1)
        XCTAssertEqual(claude.fetches, 2)
        await harness.advance(300)
        XCTAssertEqual(claude.fetches, 3)
    }

    func testAProviderCloseToEmptyIsSampledEveryTwoMinutesAndWarnsOnce() async {
        let clock = TestClock()
        let reset = clock.now.addingTimeInterval(3 * 3600)
        var percent = 80.0
        let claude = ScriptedProvider(.claude) { _ in
            okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", percent, resetsAt: reset)])
        }
        let harness = EngineHarness(providers: [claude], clock: clock) {
            $0.set(SettingKey.warningThreshold, .number(100))
            $0.set(SettingKey.criticalThreshold, .number(100))
        }
        await harness.start()
        let interval = await harness.engine.tickInterval
        XCTAssertEqual(interval, 300)
        percent = 90
        await harness.advance(300)
        let urgentInterval = await harness.engine.tickInterval
        XCTAssertEqual(urgentInterval, 120)
        XCTAssertEqual(harness.sink.notifications.map(\.level), [.lowFuel])
        XCTAssertEqual(harness.sink.notifications.first?.title, "Claude · Session (5h)")
        XCTAssertEqual(harness.sink.notifications.first?.body, "About 5 min left at this pace.")
        XCTAssertEqual(harness.sink.lastState?.providers.first?.lowFuel, true)
        XCTAssertEqual(harness.sink.lastState?.tray.lowFuel, true)
        XCTAssertEqual(harness.sink.lastState?.providers.first?.alert?.badge, .lowFuel)
        percent = 93
        await harness.advance(120)
        XCTAssertEqual(claude.fetches, 3)
        XCTAssertEqual(harness.sink.notifications.count, 1)
    }

    func testWithoutThePaceForecastNothingIsUrgent() async {
        let clock = TestClock()
        let reset = clock.now.addingTimeInterval(3 * 3600)
        var percent = 80.0
        let claude = ScriptedProvider(.claude) { _ in
            okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", percent, resetsAt: reset)])
        }
        let harness = EngineHarness(providers: [claude], clock: clock) {
            $0.set(SettingKey.showTimeToEmpty, .bool(false))
            $0.set(SettingKey.warningThreshold, .number(100))
            $0.set(SettingKey.criticalThreshold, .number(100))
        }
        await harness.start()
        percent = 90
        await harness.advance(300)
        let interval = await harness.engine.tickInterval
        XCTAssertEqual(interval, 300)
        XCTAssertTrue(harness.sink.notifications.isEmpty)
        XCTAssertEqual(harness.sink.lastState?.providers.first?.lowFuel, false)
    }

    func testManualRefreshWaitsOutItsDebounce() async {
        let clock = TestClock()
        let claude = provider(.claude, clock)
        let harness = EngineHarness(providers: [claude], clock: clock)
        await harness.start()
        await harness.send(.refresh)
        XCTAssertEqual(claude.fetches, 1)
        XCTAssertEqual(harness.sink.lastState?.refresh.manualAllowed, false)
        XCTAssertEqual(harness.sink.lastState?.refresh.manualAllowedAt, clock.now.addingTimeInterval(60))
        XCTAssertEqual(harness.sink.lastState?.refresh.manualWaitText, "Try again in 60 seconds")
        harness.sink.clear()
        await harness.advance(60)
        XCTAssertEqual(harness.sink.lastState?.refresh.manualAllowed, true)
        await harness.send(.refresh)
        XCTAssertEqual(claude.fetches, 2)
        let nextTick = await harness.engine.nextTick
        XCTAssertEqual(nextTick, clock.now.addingTimeInterval(300))
    }

    func testAStartCountsAsAManualRefresh() async {
        let clock = TestClock()
        let claude = provider(.claude, clock)
        let harness = EngineHarness(providers: [claude], clock: clock)
        await harness.start()
        clock.advance(120)
        let restarted = EngineHarness(providers: [claude], clock: clock, folder: harness.folder)
        await restarted.start()
        XCTAssertEqual(claude.fetches, 2)
        let nextTick = await restarted.engine.nextTick
        XCTAssertEqual(nextTick, clock.now.addingTimeInterval(300))
    }

    func testAStartInsideTheDebounceRefreshesOnceWhenItEnds() async {
        let clock = TestClock()
        let claude = provider(.claude, clock)
        let harness = EngineHarness(providers: [claude], clock: clock)
        await harness.start()
        clock.advance(20)
        let restarted = EngineHarness(providers: [claude], clock: clock, folder: harness.folder)
        await restarted.start()
        await restarted.advance(39)
        XCTAssertEqual(claude.fetches, 1)
        await restarted.advance(1)
        XCTAssertEqual(claude.fetches, 2)
        let nextTick = await restarted.engine.nextTick
        XCTAssertEqual(nextTick, clock.now.addingTimeInterval(300))
        await restarted.advance(299)
        XCTAssertEqual(claude.fetches, 2)
        await restarted.advance(1)
        XCTAssertEqual(claude.fetches, 3)
    }

    private func fourProviders(_ clock: TestClock) -> [ScriptedProvider] {
        ProviderID.displayOrder.map { provider($0, clock) }
    }

    private func allOn(_ settings: inout SettingsStore) {
        for id in ProviderID.displayOrder { settings.set(SettingKey.providerEnabled(id), .bool(true)) }
    }

    private func nextRefreshes(_ harness: EngineHarness) -> Set<Date?> {
        Set(harness.sink.lastState?.providers.map(\.nextRefreshAt) ?? [])
    }

    func testARefreshClickFetchesEveryProviderAndRestartsTheirTimersTogether() async {
        let clock = TestClock()
        let providers = fourProviders(clock)
        let harness = EngineHarness(providers: providers, clock: clock, configure: allOn)
        await harness.start()
        await harness.advance(30)
        await harness.send(.refresh)
        XCTAssertEqual(providers.map(\.fetches), [1, 1, 1, 1])
        XCTAssertEqual(nextRefreshes(harness), [clock.now.addingTimeInterval(270)])
        await harness.advance(31)
        await harness.send(.refresh)
        XCTAssertEqual(providers.map(\.fetches), [2, 2, 2, 2])
        XCTAssertEqual(nextRefreshes(harness), [clock.now.addingTimeInterval(300)])
        await harness.advance(299)
        XCTAssertEqual(providers.map(\.fetches), [2, 2, 2, 2])
        await harness.advance(1)
        XCTAssertEqual(providers.map(\.fetches), [3, 3, 3, 3])
    }

    func testAStartInsideTheDebounceOfOneProviderRefreshesThemAllWhenItEnds() async {
        let clock = TestClock()
        let providers = fourProviders(clock)
        let harness = EngineHarness(providers: providers, clock: clock, configure: allOn)
        await harness.start()
        clock.advance(20)
        let restarted = EngineHarness(providers: providers, clock: clock, folder: harness.folder, configure: allOn)
        await restarted.start()
        await restarted.advance(39)
        XCTAssertEqual(providers.map(\.fetches), [1, 1, 1, 1])
        await restarted.advance(1)
        XCTAssertEqual(providers.map(\.fetches), [2, 2, 2, 2])
        XCTAssertEqual(nextRefreshes(restarted), [clock.now.addingTimeInterval(300)])
    }

    func testAProviderTurnedOnJustAfterAStartDoesNotCostTheOthersTheirRefresh() async {
        let clock = TestClock()
        let providers = fourProviders(clock)
        let withoutGemini: (inout SettingsStore) -> Void = {
            self.allOn(&$0)
            $0.set(SettingKey.providerEnabled(.gemini), .bool(false))
        }
        let harness = EngineHarness(providers: providers, clock: clock, configure: withoutGemini)
        await harness.start()
        clock.advance(20)
        let restarted = EngineHarness(providers: providers, clock: clock, folder: harness.folder, configure: withoutGemini)
        await restarted.start()
        await restarted.advance(10)
        await restarted.send(.setProviderEnabled(provider: .gemini, enabled: true))
        XCTAssertEqual(providers.map(\.fetches), [1, 1, 1, 1])
        await restarted.advance(30)
        XCTAssertEqual(providers.map(\.fetches), [1, 1, 1, 1])
        await restarted.advance(30)
        XCTAssertEqual(providers.map(\.fetches), [2, 2, 2, 2])
    }

    func testAProviderTurnedOnLateJoinsTheTimerOfTheOthers() async {
        let clock = TestClock()
        let providers = fourProviders(clock)
        let harness = EngineHarness(providers: providers, clock: clock) {
            self.allOn(&$0)
            $0.set(SettingKey.providerEnabled(.gemini), .bool(false))
        }
        await harness.start()
        await harness.advance(50)
        await harness.send(.setProviderEnabled(provider: .gemini, enabled: true))
        XCTAssertEqual(providers.map(\.fetches), [1, 1, 1, 1])
        XCTAssertEqual(nextRefreshes(harness), [clock.now.addingTimeInterval(300)])
        await harness.advance(300)
        XCTAssertEqual(providers.map(\.fetches), [2, 2, 2, 2])
    }

    func testAProviderTurnedOnDuringARefreshIsFetchedRightAfterIt() async {
        let commands: [InboundMessage] = [.setProviderEnabled(provider: .gemini, enabled: true), .setup(provider: .gemini, action: .use)]
        for command in commands {
            let clock = TestClock()
            let claude = provider(.claude, clock), gemini = provider(.gemini, clock)
            let gate = FetchGate(claude)
            let harness = EngineHarness(providers: [gate, gemini], clock: clock) {
                $0.set(SettingKey.providerEnabled(.gemini), .bool(false))
            }
            await harness.start()
            gate.close()
            clock.advance(300)
            await harness.engine.poll()
            clock.advance(1)
            await harness.engine.handle(command)
            XCTAssertEqual(gemini.fetches, 0)
            gate.open()
            await harness.engine.waitForIdle()
            XCTAssertEqual([claude.fetches, gemini.fetches], [2, 1])
            XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude", "gemini"])
        }
    }

    func testAProviderTurnedOnAfterTheWaitRefreshesEveryone() async {
        let clock = TestClock()
        let providers = fourProviders(clock)
        let harness = EngineHarness(providers: providers, clock: clock) {
            self.allOn(&$0)
            $0.set(SettingKey.providerEnabled(.gemini), .bool(false))
        }
        await harness.start()
        await harness.advance(299)
        await harness.send(.setProviderEnabled(provider: .gemini, enabled: true))
        XCTAssertEqual(providers.map(\.fetches), [2, 2, 2, 1])
        XCTAssertEqual(nextRefreshes(harness), [clock.now.addingTimeInterval(300)])
    }

    func testAProviderThatNeedsASignInDoesNotSetTheCounter() async {
        let clock = TestClock()
        let claude = provider(.claude, clock)
        let xai = ScriptedProvider(.xai) { _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .xai, fetchedAt: clock.now, limits: [], status: .needsSignIn), requestSent: false)
        }
        let harness = EngineHarness(providers: [claude, xai], clock: clock, configure: allOn)
        await harness.start()
        claude.answer { _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: clock.now, limits: [],
                                                 status: .stale(reason: "Network unavailable — retrying")), requestSent: true)
        }
        await harness.advance(300)
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.ageText), ["5m ago", "5m ago"])
        XCTAssertEqual(harness.sink.lastState?.footerText, "Updated 5m ago · Next refresh in 5 mins")
    }

    func testAClickThatFetchesNothingLeavesTheTimerAlone() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock)], clock: clock)
        await harness.start()
        let tick = await harness.engine.nextTick
        await harness.advance(30)
        await harness.send(.refresh)
        let after = await harness.engine.nextTick
        XCTAssertEqual(after, tick)
    }

    func testARateLimitedProviderSitsOutAClickAndRejoinsTheOthers() async {
        let clock = TestClock()
        let providers = fourProviders(clock)
        let harness = EngineHarness(providers: providers, clock: clock, configure: allOn)
        providers[2].answer { _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .xai, fetchedAt: clock.now, limits: [],
                                                 status: .rateLimited(until: clock.now, wait: 900)), requestSent: true)
        }
        await harness.start()
        await harness.advance(61)
        await harness.send(.refresh)
        XCTAssertEqual(providers.map(\.fetches), [2, 2, 1, 2])
        for _ in 0..<2 { await harness.advance(300) }
        XCTAssertEqual(providers.map(\.fetches), [4, 4, 1, 4])
        await harness.advance(300)
        XCTAssertEqual(providers.map(\.fetches), [5, 5, 2, 5])
    }

    func testAProviderCloseToEmptyIsSampledAloneAndTheCounterFollowsIt() async {
        let clock = TestClock()
        let reset = clock.now.addingTimeInterval(3 * 3600)
        var percent = 80.0
        let claude = ScriptedProvider(.claude) { _ in
            okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", percent, resetsAt: reset)])
        }
        let xai = provider(.xai, clock)
        let harness = EngineHarness(providers: [claude, xai], clock: clock, configure: allOn)
        await harness.start()
        percent = 90
        await harness.advance(300)
        percent = 93
        await harness.advance(120)
        XCTAssertEqual([claude.fetches, xai.fetches], [3, 2])
        XCTAssertEqual(harness.sink.lastState?.footerText, "Updated now · Next refresh in 2 mins")
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.ageText), ["now", "now"])
        await harness.send(.refresh)
        XCTAssertEqual([claude.fetches, xai.fetches], [3, 2])
        XCTAssertEqual(harness.sink.lastState?.refresh.manualAllowed, false)
        await harness.advance(60)
        await harness.send(.refresh)
        XCTAssertEqual([claude.fetches, xai.fetches], [4, 3])
    }

    func testAThresholdAlertsOncePerWindowAcrossRestarts() async {
        let clock = TestClock()
        var reset = clock.now.addingTimeInterval(3600)
        let claude = ScriptedProvider(.claude) { _ in
            okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 70, resetsAt: reset)])
        }
        let harness = EngineHarness(providers: [claude], clock: clock)
        await harness.start()
        XCTAssertEqual(harness.sink.notifications, [NotifyMessage(id: "claude#session#warning", provider: "claude",
                                                                  title: "Claude · Session (5h) at 70%",
                                                                  body: "Running low: past the 65% warning.", level: .warning)])
        XCTAssertEqual(harness.sink.lastState?.alerts.active, true)
        XCTAssertEqual(harness.sink.lastState?.providers.first?.alert?.badge, .warning)
        await harness.advance(300)
        XCTAssertEqual(harness.sink.notifications.count, 1)
        XCTAssertEqual(harness.sink.lastState?.alerts.active, false)

        let restarted = EngineHarness(providers: [claude], clock: clock, folder: harness.folder)
        clock.advance(300)
        await restarted.start()
        XCTAssertTrue(restarted.sink.notifications.isEmpty)

        reset = reset.addingTimeInterval(5 * 3600)
        await restarted.advance(300)
        XCTAssertEqual(restarted.sink.notifications.map(\.id), ["claude#session#warning"])
    }

    func testCriticalIsTheOneNotificationForALimitPastBothThresholds() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.openai, clock, percent: 91)], clock: clock)
        await harness.start()
        XCTAssertEqual(harness.sink.notifications.map(\.id), ["openai#session#critical"])
        XCTAssertEqual(harness.sink.notifications.first?.body, "Critical gas limit reached (85%).")
        XCTAssertEqual(harness.sink.lastState?.providers.first?.alert?.badge, .critical)
    }

    func testAChangedThresholdReArmsTheAlert() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock, percent: 70)], clock: clock)
        await harness.start()
        await harness.send(.setSetting(key: SettingKey.warningThreshold, value: .number(60)))
        await harness.advance(300)
        XCTAssertEqual(harness.sink.notifications.map(\.body),
                       ["Running low: past the 65% warning.", "Running low: past the 60% warning."])
    }

    func testAlertsEndAfterTheBlink() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock, percent: 70)], clock: clock)
        await harness.start()
        XCTAssertEqual(harness.sink.lastState?.alerts.endsAt, clock.now.addingTimeInterval(AlertBlink.duration))
        await harness.advance(AlertBlink.duration)
        XCTAssertEqual(harness.sink.lastState?.alerts.active, false)
        XCTAssertNil(harness.sink.lastState?.providers.first?.alert)
    }

    func testADisabledProviderIsHiddenAndNotFetched() async {
        let clock = TestClock()
        let claude = provider(.claude, clock)
        let openai = provider(.openai, clock, percent: 99)
        let harness = EngineHarness(providers: [claude, openai], clock: clock)
        await harness.start()
        await harness.send(.setProviderEnabled(provider: .openai, enabled: false))
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude"])
        XCTAssertEqual(harness.sink.lastState?.settings["providerEnabled.openai"], .bool(false))
        XCTAssertEqual(harness.sink.lastState?.tray.providerId, "claude")
        XCTAssertFalse(harness.sink.lastState?.tray.tooltip.contains("OpenAI") ?? true)
        await harness.advance(300)
        XCTAssertEqual(openai.fetches, 1)
        XCTAssertEqual(claude.fetches, 2)
    }

    func testTurningAProviderOnRefreshesIt() async {
        let clock = TestClock()
        let openai = provider(.openai, clock)
        let harness = EngineHarness(providers: [provider(.claude, clock), openai], clock: clock) {
            $0.set(SettingKey.providerEnabled(.openai), .bool(false))
        }
        await harness.start()
        XCTAssertEqual(openai.fetches, 0)
        await harness.send(.setProviderEnabled(provider: .openai, enabled: true))
        XCTAssertEqual(openai.fetches, 1)
        XCTAssertEqual(harness.sink.lastState?.providers.map(\.id), ["claude", "openai"])
    }

    func testTheLastProviderStaysOn() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock) {
            $0.set(SettingKey.providerEnabled(.openai), .bool(false))
        }
        await harness.start()
        await harness.send(.setProviderEnabled(provider: .claude, enabled: false))
        XCTAssertEqual(harness.sink.lastState?.settings["providerEnabled.claude"], .bool(true))
        XCTAssertEqual(harness.sink.lastState?.availableProviders.first?.canDisable, false)
    }

    func testReconnectingRefreshesEachProviderAsSoonAsItsFloorAllows() async {
        let clock = TestClock()
        let claude = provider(.claude, clock)
        let harness = EngineHarness(providers: [claude], clock: clock)
        await harness.start()
        let start = clock.now
        await harness.advance(100)
        await harness.send(.networkChanged(connected: false))
        await harness.send(.networkChanged(connected: true))
        XCTAssertEqual(claude.fetches, 1)
        XCTAssertEqual(harness.sink.lastState?.providers.first?.nextRefreshAt, start.addingTimeInterval(270))
        await harness.advance(170)
        XCTAssertEqual(claude.fetches, 2)
        await harness.advance(1)
        let next = await harness.engine.nextRefresh(for: .claude)
        XCTAssertEqual(next, start.addingTimeInterval(570))
    }

    func testTheSameNetworkStateTwiceDoesNothing() async {
        let clock = TestClock()
        let claude = provider(.claude, clock)
        let harness = EngineHarness(providers: [claude], clock: clock)
        await harness.start()
        await harness.advance(280)
        await harness.send(.networkChanged(connected: true))
        XCTAssertEqual(claude.fetches, 1)
    }

    func testNextRefreshLandsOnATickAfterTheProvidersFloor() async {
        let clock = TestClock()
        let slow = provider(.claude, clock, minimumInterval: 400)
        let harness = EngineHarness(providers: [slow], clock: clock)
        await harness.start()
        let provider = harness.sink.lastState?.providers.first
        XCTAssertEqual(provider?.nextRefreshAt, clock.now.addingTimeInterval(600))
        XCTAssertEqual(provider?.nextRefreshText, "in 10 mins")
        XCTAssertEqual(harness.sink.lastState?.footerText, "Updated now · Next refresh in 10 mins")
    }

    func testEveryCommandIsAnsweredWithState() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock), provider(.openai, clock)], clock: clock)
        await harness.start()
        let commands: [InboundMessage] = [.refresh, .setSetting(key: "usageDisplay", value: .string("used")),
                                          .setSetting(key: "warningThreshold", value: .string("bad")),
                                          .setProviderEnabled(provider: .openai, enabled: false),
                                          .copyDiagnostics, .menuOpened, .networkChanged(connected: false)]
        for command in commands {
            harness.sink.clear()
            await harness.engine.handle(command)
            XCTAssertEqual(harness.sink.messages.last?.type, "state", "\(command)")
        }
        XCTAssertEqual(harness.sink.lastState?.settings["usageDisplay"], .string("used"))
        XCTAssertEqual(harness.sink.lastState?.providers.first?.limits.first?.percentText, "20%")
    }

    func testQuitStopsAndMalformedLinesAreIgnored() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock)], clock: clock)
        await harness.start()
        let keepsGoing = await harness.engine.handle(line: "{oops")
        let unknown = await harness.engine.handle(line: #"{"type":"selfDestruct"}"#)
        let quits = await harness.engine.handle(line: #"{"type":"quit"}"#)
        XCTAssertTrue(keepsGoing)
        XCTAssertTrue(unknown)
        XCTAssertFalse(quits)
        XCTAssertTrue(UsageLog.recentLines().contains { $0.hasSuffix("engine ignored a line it could not read") })
    }

    func testStateComesAtLeastOnceAMinute() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock)], clock: clock)
        await harness.start()
        harness.sink.clear()
        await harness.advance(30)
        XCTAssertTrue(harness.sink.states.isEmpty)
        await harness.advance(30)
        XCTAssertEqual(harness.sink.states.count, 1)
    }

    func testDiagnosticsNameTheSystemAndTheSignInFiles() async {
        let clock = TestClock()
        let harness = EngineHarness(providers: [provider(.claude, clock)], clock: clock)
        await harness.start()
        await harness.send(.copyDiagnostics)
        let text = harness.sink.messages.compactMap { message -> String? in
            if case .diagnostics(let diagnostics) = message { return diagnostics.text } else { return nil }
        }.first ?? ""
        XCTAssertTrue(text.hasPrefix("gas 1.2.3 · Windows 10.0.26200 · "))
        XCTAssertTrue(text.contains("Claude Code · ~/.claude/.credentials.json · not found"))
        XCTAssertTrue(text.contains("== State"))
    }

    func testAProblemStatusKeepsTheLastGoodNumbers() async {
        let clock = TestClock()
        let claude = provider(.claude, clock, percent: 44)
        let harness = EngineHarness(providers: [claude], clock: clock)
        await harness.start()
        claude.answer { _ in
            FetchOutcome(snapshot: UsageSnapshot(provider: .claude, fetchedAt: clock.now, limits: [],
                                                 status: .stale(reason: "Network unavailable — retrying")),
                         requestSent: true)
        }
        await harness.advance(300)
        let state = harness.sink.lastState?.providers.first
        XCTAssertEqual(state?.status.kind, .stale)
        XCTAssertEqual(state?.status.message, "Network unavailable — retrying")
        XCTAssertEqual(state?.limits.first?.percentUsed, 44)
        XCTAssertNotNil(state?.dataFromText)
    }
}
