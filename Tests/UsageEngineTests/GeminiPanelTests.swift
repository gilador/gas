import XCTest
@testable import UsageCore
@testable import UsageEngine

final class GeminiPanelTests: XCTestCase {
    private func state(_ provider: ProviderID, _ limits: [UsageLimit]) -> ProviderState {
        let snapshot = UsageSnapshot(provider: provider, fetchedAt: ProtocolFixtures.now, limits: limits, status: .ok)
        return StateBuilder.provider(snapshot, input: StateInput(
            now: ProtocolFixtures.now, board: UsageBoard(snapshots: [snapshot]), history: UsageHistory(),
            settings: ProtocolFixtures.settings(.windows, [SettingKey.providerEnabled(provider): .bool(true)]),
            nextRefresh: [:], platform: .windows))
    }

    private let session = makeLimit("session", "Session (5h)", 2)
    private let weekly = makeLimit("weekly_all", "Weekly", 90)
    private let scoped = makeLimit("weekly_scoped#Gemini 4 Argon", "Weekly (Gemini 4 Argon)", 40)

    func testGeminisSingleBarShowsOnlyTheHeadlineLimit() {
        for limits in [[session, weekly], [makeLimit("session", "Session (5h)", 95), makeLimit("weekly_all", "Weekly", 10)]] {
            let gemini = state(.gemini, limits)
            XCTAssertNil(gemini.panel.backLimitId)
            XCTAssertEqual(gemini.panel.frontLimitId, gemini.headlineLimitId)
            XCTAssertEqual(gemini.panel.doubleBarLimitIds, ["session", "weekly_all"])
        }
        XCTAssertNil(state(.gemini, []).panel.frontLimitId)
    }

    func testGeminiHasNoPerModelPointerButKeepsItsRow() {
        let gemini = state(.gemini, [session, weekly, scoped])
        XCTAssertNil(gemini.scopedLimitId)
        XCTAssertEqual(gemini.weeklyLimitId, "weekly_all")
        XCTAssertEqual(gemini.limits.map(\.id), ["session", "weekly_all", scoped.id])
    }

    func testTheOtherProvidersKeepBothLayersAndThePointer() {
        for provider in ProviderID.allCases where provider != .gemini {
            let other = state(provider, [session, weekly, scoped])
            XCTAssertEqual(other.panel.backLimitId, "session", provider.rawValue)
            XCTAssertEqual(other.panel.frontLimitId, "weekly_all", provider.rawValue)
            XCTAssertEqual(other.scopedLimitId, scoped.id, provider.rawValue)
        }
    }

    func testADailyLimitIsGreenWithItsOwnLetter() {
        let gemini = state(.gemini, [makeLimit("daily_pro", "Pro (24h)", 30), makeLimit("daily_flash", "Flash (24h)", 85)])
        XCTAssertEqual(gemini.limits.map(\.palette), [.green, .orange])
        XCTAssertEqual(gemini.limits.map(\.barLetter), ["d", "d"])
        XCTAssertNil(gemini.limits[0].purpleLevel)
        XCTAssertEqual(gemini.panel.doubleBarLimitIds, ["daily_flash"])
    }
}
