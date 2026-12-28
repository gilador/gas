import XCTest
@testable import UsageCore
@testable import UsageEngine

final class WhatsNewTests: XCTestCase {
    private func harness(folder: URL = temporaryDirectory(), forced: Bool = false,
                         configure: @escaping (inout SettingsStore) -> Void = { _ in }) -> EngineHarness {
        let clock = TestClock()
        let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
        return EngineHarness(providers: [claude], clock: clock, folder: folder, whatsNewForced: forced, configure: configure)
    }

    private func existingInstall(_ settings: inout SettingsStore) {
        settings.set(SettingKey.setupShown, .bool(true))
    }

    private func storedRevision(_ folder: URL) -> JSONValue? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("settings.json")),
              let object = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        return object[WhatsNewNotes.seenKey]
    }

    func testTheWindowsNotesAreFixedTextWithIconKeys() {
        XCTAssertEqual(WhatsNewNotes.revision, 8)
        XCTAssertEqual(WhatsNewNotes.seenKey, "whatsNewSeenRevision")
        XCTAssertEqual(WhatsNewNotes.title, "What's new in gas")
        XCTAssertEqual(WhatsNewNotes.notes.latest, [
            WhatsNewItem(icon: "fixes", title: "Codex is found right away", detail: "gas finds Codex right after gas is installed or updated, and Set up no longer stops with an install error."),
            WhatsNewItem(icon: "login", title: "Sign in again from gas", detail: "Switched accounts? When gas can't renew a sign-in, a Sign in button opens the page you need, and your usage updates right after."),
            WhatsNewItem(icon: "login", title: "OpenAI token renewal", detail: "When the OpenAI token expires, gas lets Codex renew it. Turn it off in Settings → Providers."),
            WhatsNewItem(icon: "update", title: "Clearer update check", detail: "When GitHub is busy, gas tells you when to try again.")
        ])
    }

    func testTheWindowsNotesHaveNoProblems() {
        XCTAssertEqual(WhatsNewNotes.notes.problems, [])
    }

    func testTheHistoryHoldsEachEarlierWindowsRelease() {
        XCTAssertEqual(WhatsNewNotes.notes.history.map(\.version), ["1.0.45", "1.0.43", "1.0.42", "1.0.40"])
        XCTAssertEqual(WhatsNewNotes.notes.history.map { $0.items.map(\.title) },
                       [["Gemini & Antigravity support", "Only the tools you have", "Refresh updates everything"],
                        ["Never miss a reset", "Show gas some love"], ["Bug fixes"], ["Settings sidebar", "Minimized panel", "Launch at login", "Updates"]])
        XCTAssertEqual(WhatsNewNotes.notes.history.flatMap { $0.items.map(\.icon) }, ["gemini", "fixes", "update", "resets", "heart", "fixes", "sidebar", "panel", "login", "update"])
    }

    func testTheStateCarriesTheHistoryApartFromTheLatest() async {
        let harness = harness(configure: existingInstall)
        await harness.start()
        let history = harness.sink.lastState?.whatsNew.history
        XCTAssertEqual(history?.map(\.version), WhatsNewNotes.notes.history.map(\.version))
        XCTAssertEqual(history?.map(\.items), WhatsNewNotes.notes.history.map(\.items))
    }

    func testInSeasonTheFirstItemGreetsTheSeason() {
        let detail = "A festive hat sits on the floating panel. Turn it off in Settings → Floating panel."
        XCTAssertEqual(WhatsNewNotes.items(.christmas),
                       [WhatsNewItem(icon: "holiday-christmas", title: "Merry Christmas 🎄", detail: detail)] + WhatsNewNotes.notes.latest)
        XCTAssertEqual(WhatsNewNotes.items(.newYear),
                       [WhatsNewItem(icon: "holiday-newyear", title: "Happy New Year 🎉", detail: detail)] + WhatsNewNotes.notes.latest)
        XCTAssertEqual(WhatsNewNotes.items(nil), WhatsNewNotes.notes.latest)
        XCTAssertLessThanOrEqual(WhatsNewNotes.notes.latest.count, 5)
    }

    func testTheSeasonalItemFollowsTheDateNotTheDecorationSwitch() async {
        let iso = ISO8601DateFormatter()
        for (date, icon) in [("2026-12-17T00:00:00Z", "holiday-christmas"), ("2027-01-01T08:00:00Z", "holiday-newyear"),
                             ("2026-12-16T23:59:59Z", "fixes"), ("2027-01-02T00:00:00Z", "fixes")] {
            let clock = TestClock(iso.date(from: date)!)
            let claude = ScriptedProvider(.claude) { _ in okOutcome(.claude, at: clock.now, [makeLimit("session", "Session (5h)", 10)]) }
            let harness = EngineHarness(providers: [claude], clock: clock) {
                $0.set(SettingKey.setupShown, .bool(true))
                $0.set(SettingKey.holidayDecoration, .bool(false))
            }
            await harness.start()
            XCTAssertEqual(harness.sink.lastState?.whatsNew.items.first?.icon, icon, date)
            XCTAssertNil(harness.sink.lastState?.panel.seasonalTheme, date)
        }
    }

    func testAnExistingInstallThatNeverSawTheNotesShowsThem() async {
        let harness = harness(configure: existingInstall)
        await harness.start()
        let whatsNew = harness.sink.lastState?.whatsNew
        XCTAssertEqual(whatsNew?.unseen, true)
        XCTAssertEqual(whatsNew?.revision, 8)
        XCTAssertEqual(whatsNew?.title, "What's new in gas")
        XCTAssertEqual(whatsNew?.items, WhatsNewNotes.notes.latest)
        XCTAssertEqual(harness.sink.lastState?.tray.dot, true)
    }

    func testWhatsNewSeenStoresTheRevisionAndKeepsItAcrossARestart() async {
        let folder = temporaryDirectory()
        let first = harness(folder: folder, configure: existingInstall)
        await first.start()
        await first.send(.whatsNewSeen)
        XCTAssertEqual(first.sink.lastState?.whatsNew.unseen, false)
        XCTAssertEqual(first.sink.lastState?.tray.dot, false)
        XCTAssertEqual(storedRevision(folder), .number(8))

        let second = harness(folder: folder)
        await second.start()
        XCTAssertEqual(second.sink.lastState?.whatsNew.unseen, false)
    }

    func testOnlyAnOlderRevisionShowsTheNotesAgain() async {
        for (stored, unseen) in [(7.0, true), (8.0, false), (9.0, false)] {
            let harness = harness {
                $0.set(SettingKey.setupShown, .bool(true))
                $0.markWhatsNewSeen(Int(stored))
            }
            await harness.start()
            XCTAssertEqual(harness.sink.lastState?.whatsNew.unseen, unseen, "stored \(stored)")
        }
    }

    func testSetSettingCannotChangeTheSeenRevision() async {
        let folder = temporaryDirectory()
        let harness = harness(folder: folder, configure: existingInstall)
        await harness.start()
        await harness.send(.setSetting(key: WhatsNewNotes.seenKey, value: .number(8)))
        XCTAssertEqual(harness.sink.lastState?.whatsNew.unseen, true)
        XCTAssertNil(harness.sink.lastState?.settings[WhatsNewNotes.seenKey])
        XCTAssertNil(storedRevision(folder))

        await harness.send(.whatsNewSeen)
        await harness.send(.setSetting(key: WhatsNewNotes.seenKey, value: .number(1)))
        XCTAssertEqual(storedRevision(folder), .number(8))
        XCTAssertEqual(harness.sink.lastState?.whatsNew.unseen, false)
    }

    func testAFreshInstallNeverShowsTheNotes() async {
        let folder = temporaryDirectory()
        let first = harness(folder: folder)
        await first.start()
        XCTAssertTrue(first.sink.states.allSatisfy { !$0.whatsNew.unseen })
        XCTAssertNil(storedRevision(folder))

        await first.send(.setSetting(key: SettingKey.setupShown, value: .bool(true)))
        XCTAssertEqual(storedRevision(folder), .number(8))
        XCTAssertEqual(first.sink.lastState?.whatsNew.unseen, false)

        let second = harness(folder: folder)
        await second.start()
        XCTAssertEqual(second.sink.lastState?.whatsNew.unseen, false)
    }

    func testMarkingSetupShownLaterDoesNotHideNotesOfAnExistingInstall() async {
        let folder = temporaryDirectory()
        let harness = harness(folder: folder, configure: existingInstall)
        await harness.start()
        await harness.send(.setSetting(key: SettingKey.setupShown, value: .bool(true)))
        XCTAssertNil(storedRevision(folder))
        XCTAssertEqual(harness.sink.lastState?.whatsNew.unseen, true)
    }

    func testTheDebugSwitchShowsTheNotesUntilTheyAreSeen() async {
        let harness = harness(forced: true) {
            $0.set(SettingKey.setupShown, .bool(true))
            $0.markWhatsNewSeen(WhatsNewNotes.revision)
        }
        await harness.start()
        XCTAssertEqual(harness.sink.lastState?.whatsNew.unseen, true)
        await harness.send(.whatsNewSeen)
        XCTAssertEqual(harness.sink.lastState?.whatsNew.unseen, false)
    }

    func testTheDebugSwitchWorksOnlyInDebugBuilds() {
        XCTAssertTrue(WhatsNewNotes.forcedUnseen(environment: ["GAS_DEBUG_WHATSNEW": "1"], isDebug: true))
        XCTAssertFalse(WhatsNewNotes.forcedUnseen(environment: ["GAS_DEBUG_WHATSNEW": "1"], isDebug: false))
        XCTAssertFalse(WhatsNewNotes.forcedUnseen(environment: ["GAS_DEBUG_WHATSNEW": ""], isDebug: true))
        XCTAssertFalse(WhatsNewNotes.forcedUnseen(environment: [:], isDebug: true))
    }

    func testTheCommandDecodesAndEncodes() {
        XCTAssertEqual(MessageCodec.decodeInbound(#"{"type":"whatsNewSeen"}"#), .whatsNewSeen)
        XCTAssertEqual(MessageCodec.decodeInbound(MessageCodec.encodeInbound(.whatsNewSeen)), .whatsNewSeen)
    }

    func testTheStoredRevisionIgnoresValuesThatAreNotARevision() throws {
        let folder = temporaryDirectory()
        let url = folder.appendingPathComponent("settings.json")
        for raw in [#""3""#, "-1", "2.5", "true", "null"] {
            try Data(#"{"setupShown":true,"whatsNewSeenRevision":\#(raw)}"#.utf8).write(to: url)
            XCTAssertNil(SettingsStore(fileURL: url, providers: [.claude]).whatsNewSeenRevision, raw)
        }
        try Data(#"{"whatsNewSeenRevision":2}"#.utf8).write(to: url)
        var store = SettingsStore(fileURL: url, providers: [.claude])
        XCTAssertEqual(store.whatsNewSeenRevision, 2)
        store.markWhatsNewSeen(1)
        XCTAssertEqual(store.whatsNewSeenRevision, 2)
    }
}
