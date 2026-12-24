import XCTest
@testable import UsageCore

final class ProviderSeedTests: XCTestCase {
    private func flags(chosen: [ProviderID: Bool] = [:], installed: Set<ProviderID>) -> [ProviderID: Bool] {
        ProviderSeed.flags(providers: ProviderID.displayOrder, chosen: chosen, installed: installed)
    }

    func testFlagsTheUserDidNotChooseFollowWhatIsInstalled() {
        XCTAssertEqual(flags(installed: [.claude]), [.claude: true, .openai: false, .xai: false, .gemini: false])
        XCTAssertEqual(flags(installed: [.xai]), [.claude: false, .openai: false, .xai: true, .gemini: false])
        XCTAssertEqual(flags(installed: [.gemini]), [.claude: false, .openai: false, .xai: false, .gemini: true])
        XCTAssertEqual(flags(installed: Set(ProviderID.displayOrder)), [.claude: true, .openai: true, .xai: true, .gemini: true])
    }

    func testWithNothingInstalledNothingIsWritten() {
        XCTAssertEqual(flags(installed: []), [:])
    }

    func testAFlagTheUserChoseIsNeverWritten() {
        XCTAssertEqual(flags(chosen: [.openai: false], installed: [.claude, .openai]), [.claude: true, .xai: false, .gemini: false])
        XCTAssertEqual(flags(chosen: [.xai: true], installed: [.claude]), [.claude: true, .openai: false, .gemini: false])
        XCTAssertEqual(flags(chosen: [.gemini: false], installed: [.claude, .gemini]), [.claude: true, .openai: false, .xai: false])
        XCTAssertEqual(flags(chosen: [.claude: true, .openai: false, .xai: false, .gemini: false], installed: [.openai, .xai, .gemini]), [:])
    }

    func testAProviderTheUserTurnedOnKeepsTheOthersFollowing() {
        XCTAssertEqual(flags(chosen: [.claude: true], installed: []), [.openai: false, .xai: false, .gemini: false])
    }

    func testNothingIsWrittenWhenEveryProviderWouldBeOff() {
        XCTAssertEqual(flags(chosen: [.claude: false], installed: []), [:])
        XCTAssertEqual(flags(chosen: [.claude: false], installed: [.claude]), [:])
    }

    func testAProviderWorksWhenItsLastFetchIsOkStaleOrRateLimited() {
        let working: [FetchStatus] = [.ok, .stale(reason: "offline", fix: .signIn),
                                      .rateLimited(until: Date(timeIntervalSince1970: 1_000), wait: 60)]
        for status in working { XCTAssertTrue(ProviderSeed.works(status), "\(status)") }
        let notWorking: [FetchStatus?] = [.needsSignIn, .keychainDenied, .error(message: "offline"), nil]
        for status in notWorking { XCTAssertFalse(ProviderSeed.works(status), String(describing: status)) }
    }

    func testAStoredFlagIsTheUsersChoiceUnlessItIsMarkedAutomatic() {
        XCTAssertEqual(ProviderSeed.chosen(stored: [.claude: true, .openai: false], automatic: []), [.claude: true, .openai: false])
        XCTAssertEqual(ProviderSeed.chosen(stored: [.claude: true, .openai: false], automatic: [.claude]), [.openai: false])
        XCTAssertEqual(ProviderSeed.chosen(stored: [:], automatic: [.xai]), [:])
    }

    func testAnAutomaticFlagFollowsTheToolInBothDirections() {
        let stored: [ProviderID: Bool] = [.claude: true, .openai: false, .xai: false, .gemini: false]
        let chosen = ProviderSeed.chosen(stored: stored, automatic: [.claude, .openai])
        XCTAssertEqual(flags(chosen: chosen, installed: [.openai, .xai]), [.claude: false, .openai: true])
        XCTAssertEqual(flags(chosen: chosen, installed: []), [:])
    }

    func testEveryLookupRunsAtTheSameTimeAndOnlyTheFoundToolsCount() async {
        let waiting = Rendezvous(ProviderID.displayOrder.count)
        let found = await ProviderSeed.installed(among: ProviderID.displayOrder) { provider in
            await waiting.arrive()
            return provider != .openai
        }
        XCTAssertEqual(found, [.claude, .xai, .gemini])
    }

    func testOnlyTheOfferedProvidersGetAFlag() {
        XCTAssertEqual(ProviderSeed.flags(providers: [.claude, .openai], chosen: [:], installed: [.claude, .xai]),
                       [.claude: true, .openai: false])
        XCTAssertEqual(ProviderSeed.flags(providers: [.claude, .openai], chosen: [.xai: true], installed: []), [:])
    }
}

/// Lets nobody through until everybody is there, so lookups one after another would never end.
private actor Rendezvous {
    private var missing: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ count: Int) { missing = count }

    func arrive() async {
        missing -= 1
        guard missing > 0 else {
            waiting.forEach { $0.resume() }
            waiting = []
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }
}
