import XCTest
@testable import UsageCore
@testable import UsageEngine

final class HolidayTests: XCTestCase {
    private func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func state(at date: Date, calendar: Calendar = utcCalendar, _ values: [String: JSONValue] = [:],
                       override: SeasonOverride? = nil) -> StateMessage {
        StateBuilder.build(StateInput(now: date, board: UsageBoard(), history: UsageHistory(),
                                      settings: ProtocolFixtures.settings(.windows, values), calendar: calendar,
                                      platform: .windows, seasonOverride: override))
    }

    private func harness(at date: Date, override: SeasonOverride? = nil,
                         configure: @escaping (inout SettingsStore) -> Void = { _ in }) -> EngineHarness {
        let clock = TestClock(date)
        let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
        return EngineHarness(providers: [claude], clock: clock, seasonOverride: override, configure: configure)
    }

    // MARK: setting

    func testTheHolidaySettingIsOnByDefaultAndCanBeChanged() async {
        XCTAssertEqual(SettingKey.holidayDecoration, "holidayDecoration")
        let harness = harness(at: utc("2026-12-20T12:00:00Z"))
        await harness.start()
        XCTAssertEqual(harness.sink.lastState?.settings[SettingKey.holidayDecoration], .bool(true))
        await harness.send(.setSetting(key: SettingKey.holidayDecoration, value: .bool(false)))
        XCTAssertEqual(harness.sink.lastState?.settings[SettingKey.holidayDecoration], .bool(false))
        XCTAssertNil(harness.sink.lastState?.panel.seasonalTheme)
        await harness.send(.setSetting(key: SettingKey.holidayDecoration, value: .string("yes")))
        XCTAssertEqual(harness.sink.lastState?.settings[SettingKey.holidayDecoration], .bool(false))
        await harness.send(.setSetting(key: SettingKey.holidayDecoration, value: .bool(true)))
        XCTAssertEqual(harness.sink.lastState?.panel.seasonalTheme, .christmas)
    }

    // MARK: panel

    func testThePanelThemeFollowsTheSharedDateRule() {
        let cases: [(String, SeasonalTheme?)] = [
            ("2026-12-16T23:59:59Z", nil),
            ("2026-12-17T00:00:00Z", .christmas),
            ("2026-12-24T12:00:00Z", .christmas),
            ("2026-12-30T23:59:59Z", .christmas),
            ("2026-12-31T00:00:00Z", .newYear),
            ("2026-12-31T23:59:59Z", .newYear),
            ("2027-01-01T00:00:00Z", .newYear),
            ("2027-01-01T23:59:59Z", .newYear),
            ("2027-01-02T00:00:00Z", nil),
            ("2027-07-04T12:00:00Z", nil)
        ]
        for (text, theme) in cases {
            XCTAssertEqual(state(at: utc(text)).panel.seasonalTheme, theme, text)
        }
    }

    func testThePanelThemeUsesTheLocalCalendar() {
        var jerusalem = Calendar(identifier: .gregorian)
        jerusalem.timeZone = TimeZone(identifier: "Asia/Jerusalem")!
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        XCTAssertEqual(state(at: utc("2026-12-16T23:00:00Z"), calendar: jerusalem).panel.seasonalTheme, .christmas)
        XCTAssertEqual(state(at: utc("2026-12-31T03:00:00Z"), calendar: newYork).panel.seasonalTheme, .christmas)
        XCTAssertEqual(state(at: utc("2027-01-02T03:00:00Z"), calendar: newYork).panel.seasonalTheme, .newYear)
    }

    func testTheSwitchHidesThePanelTheme() {
        let off = [SettingKey.holidayDecoration: JSONValue.bool(false)]
        XCTAssertNil(state(at: utc("2026-12-24T12:00:00Z"), off).panel.seasonalTheme)
        XCTAssertNil(state(at: utc("2027-01-01T12:00:00Z"), off).panel.seasonalTheme)
    }

    func testThePanelObjectHasTheShapeTheUIDecodes() throws {
        let christmas = try MessageCodec.line(.state(state(at: utc("2026-12-24T12:00:00Z"))))
        XCTAssertTrue(christmas.contains(#""panel":{"seasonalTheme":"christmas"}"#), christmas)
        let newYear = try MessageCodec.line(.state(state(at: utc("2027-01-01T12:00:00Z"))))
        XCTAssertTrue(newYear.contains(#""panel":{"seasonalTheme":"newYear"}"#), newYear)
        let none = try MessageCodec.line(.state(state(at: utc("2027-03-01T12:00:00Z"))))
        XCTAssertTrue(none.contains(#""panel":{}"#), none)
        XCTAssertFalse(none.contains("seasonalTheme"))
    }

    // MARK: midnight

    func testTheEngineSendsStateAtMidnightSoTheThemeComesAndGoesWithoutARestart() async {
        let harness = harness(at: utc("2026-12-16T23:59:50Z"))
        await harness.start()
        XCTAssertNil(harness.sink.lastState?.panel.seasonalTheme)
        let before = harness.sink.states.count
        await harness.advance(5)
        XCTAssertEqual(harness.sink.states.count, before, "nothing is due before midnight")
        await harness.advance(10)
        XCTAssertEqual(harness.sink.states.count, before + 1)
        XCTAssertEqual(harness.sink.lastState?.panel.seasonalTheme, .christmas)
        XCTAssertEqual(harness.sink.lastState?.whatsNew.items.first?.icon, "holiday-christmas")

        await harness.advance(14 * 86_400 - 30)
        XCTAssertEqual(harness.sink.lastState?.panel.seasonalTheme, .christmas)
        let lastDay = harness.sink.states.count
        await harness.advance(30)
        XCTAssertEqual(harness.sink.states.count, lastDay + 1)
        XCTAssertEqual(harness.sink.lastState?.panel.seasonalTheme, .newYear)

        await harness.advance(2 * 86_400 - 20)
        let newYearsDay = harness.sink.states.count
        await harness.advance(20)
        XCTAssertEqual(harness.sink.states.count, newYearsDay + 1)
        XCTAssertNil(harness.sink.lastState?.panel.seasonalTheme)
        XCTAssertNotEqual(harness.sink.lastState?.whatsNew.items.first?.icon, "holiday-newyear")
    }

    // MARK: debug override

    func testTheDebugThemeWorksOnlyInDebugBuilds() {
        XCTAssertEqual(SeasonOverride.debug(environment: ["GAS_DEBUG_THEME": "christmas"], isDebug: true), SeasonOverride(.christmas))
        XCTAssertEqual(SeasonOverride.debug(environment: ["GAS_DEBUG_THEME": "newyear"], isDebug: true), SeasonOverride(.newYear))
        XCTAssertEqual(SeasonOverride.debug(environment: ["GAS_DEBUG_THEME": "NewYear"], isDebug: true), SeasonOverride(.newYear))
        XCTAssertEqual(SeasonOverride.debug(environment: ["GAS_DEBUG_THEME": "none"], isDebug: true), SeasonOverride(nil))
        XCTAssertNil(SeasonOverride.debug(environment: ["GAS_DEBUG_THEME": "halloween"], isDebug: true))
        XCTAssertNil(SeasonOverride.debug(environment: ["GAS_DEBUG_THEME": ""], isDebug: true))
        XCTAssertNil(SeasonOverride.debug(environment: [:], isDebug: true))
        for value in ["christmas", "newyear", "none"] {
            XCTAssertNil(SeasonOverride.debug(environment: ["GAS_DEBUG_THEME": value], isDebug: false), value)
        }
    }

    func testTheDebugThemeForcesThePanelAndTheWhatsNewItem() async {
        let summer = utc("2027-07-04T12:00:00Z")
        let forced = harness(at: summer, override: SeasonOverride(.christmas)) { $0.set(SettingKey.setupShown, .bool(true)) }
        await forced.start()
        XCTAssertEqual(forced.sink.lastState?.panel.seasonalTheme, .christmas)
        XCTAssertEqual(forced.sink.lastState?.whatsNew.items.first?.title, "Merry Christmas 🎄")

        let none = harness(at: utc("2026-12-24T12:00:00Z"), override: SeasonOverride(nil))
        await none.start()
        XCTAssertNil(none.sink.lastState?.panel.seasonalTheme)
        XCTAssertEqual(none.sink.lastState?.whatsNew.items, WhatsNewNotes.notes.latest)

        XCTAssertEqual(state(at: summer, override: SeasonOverride(.newYear)).panel.seasonalTheme, .newYear)
        XCTAssertNil(state(at: summer, [SettingKey.holidayDecoration: .bool(false)], override: SeasonOverride(.newYear)).panel.seasonalTheme)
    }
}
