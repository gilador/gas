import XCTest
@testable import UsageCore
@testable import UsageEngine

final class SettingsStoreTests: XCTestCase {
    private func store(_ folder: URL, _ platform: EnginePlatform = .windows) -> SettingsStore {
        SettingsStore(fileURL: folder.appendingPathComponent("settings.json"), providers: platform.providers)
    }

    func testDefaultsMatchTheMacApp() {
        let settings = store(temporaryDirectory())
        XCTAssertEqual(settings.values, [
            "warningThreshold": .number(65), "criticalThreshold": .number(85),
            "usageDisplay": .string("remaining"), "showResetCountdown": .bool(true), "showTimeToEmpty": .bool(true),
            "showDesktopPanel": .bool(true), "panelExtended": .bool(false), "panelMinimized": .bool(false),
            "panelHorizontal": .bool(false),
            "panelTransparency": .number(0.05), "desktopPanelOriginX": .null, "desktopPanelOriginY": .null,
            "renewClaudeToken": .bool(true), "renewOpenAIToken": .bool(true), "checkForUpdates": .bool(true), "launchAtLogin": .bool(true),
            "holidayDecoration": .bool(true), "notifyNewReset": .bool(true),
            "setupShown": .bool(false),
            "providerEnabled.claude": .bool(true), "providerEnabled.openai": .bool(true), "providerEnabled.xai": .bool(false),
            "providerEnabled.gemini": .bool(false)
        ])
    }

    func testProviderDefaultsFollowProviderID() {
        let settings = store(temporaryDirectory(), .macos)
        XCTAssertEqual(settings.value("providerEnabled.xai"), .bool(ProviderID.xai.isEnabledByDefault))
        XCTAssertEqual(settings.enabledProviders, [.claude, .openai])
    }

    func testAChangeIsSavedAndReadBack() {
        let folder = temporaryDirectory()
        var settings = store(folder)
        XCTAssertEqual(settings.set("warningThreshold", .number(70)), .changed)
        XCTAssertEqual(settings.set("usageDisplay", .string("used")), .changed)
        let reread = store(folder)
        XCTAssertEqual(reread.warningThreshold, 70)
        XCTAssertEqual(reread.usageDisplay, .used)
    }

    func testUnknownKeysSurviveARewrite() throws {
        let folder = temporaryDirectory()
        let url = folder.appendingPathComponent("settings.json")
        try Data(#"{"futureSetting":{"nested":[1,2]},"warningThreshold":60}"#.utf8).write(to: url)
        var settings = store(folder)
        XCTAssertEqual(settings.warningThreshold, 60)
        settings.set("panelHorizontal", .bool(true))
        let saved = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        XCTAssertEqual(saved["futureSetting"], .object(["nested": .array([.number(1), .number(2)])]))
        XCTAssertEqual(saved["warningThreshold"], .number(60))
        XCTAssertEqual(saved["panelHorizontal"], .bool(true))
    }

    func testACorruptFileStartsFromDefaultsAndIsKeptUntilAChange() throws {
        let folder = temporaryDirectory()
        let url = folder.appendingPathComponent("settings.json")
        let corrupt = Data("{not json".utf8)
        try corrupt.write(to: url)
        var settings = store(folder)
        XCTAssertEqual(settings.warningThreshold, 65)
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
        settings.set("criticalThreshold", .number(90))
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))["criticalThreshold"], .number(90))
    }

    func testInvalidValuesAreRejected() {
        var settings = store(temporaryDirectory())
        XCTAssertEqual(settings.set("warningThreshold", .number(14)), .rejected)
        XCTAssertEqual(settings.set("warningThreshold", .number(101)), .rejected)
        XCTAssertEqual(settings.set("warningThreshold", .string("70")), .rejected)
        XCTAssertEqual(settings.set("showTimeToEmpty", .number(1)), .rejected)
        XCTAssertEqual(settings.set("usageDisplay", .string("percent")), .rejected)
        XCTAssertEqual(settings.set("panelTransparency", .number(1.5)), .rejected)
        XCTAssertEqual(settings.set("desktopPanelOriginX", .string("left")), .rejected)
        XCTAssertEqual(settings.set("menuBarFontSize", .number(13)), .rejected)
        XCTAssertEqual(settings.set("providerEnabled.copilot", .bool(true)), .rejected)
        XCTAssertEqual(settings.set("providerEnabled.gemini", .string("yes")), .rejected)
        XCTAssertEqual(settings.warningThreshold, 65)
    }

    func testNumbersSnapToTheirSteps() {
        var settings = store(temporaryDirectory())
        settings.set("warningThreshold", .number(70.4))
        settings.set("panelTransparency", .number(0.33))
        XCTAssertEqual(settings.warningThreshold, 70)
        XCTAssertEqual(settings.value("panelTransparency"), .number(0.35))
    }

    func testAStoredValueOutOfRangeReadsAsTheDefault() throws {
        let folder = temporaryDirectory()
        try Data(#"{"warningThreshold":3,"showTimeToEmpty":"no"}"#.utf8).write(to: folder.appendingPathComponent("settings.json"))
        let settings = store(folder)
        XCTAssertEqual(settings.warningThreshold, 65)
        XCTAssertTrue(settings.showsTimeToEmpty)
    }

    func testPanelPositionCanBeSetAndCleared() {
        var settings = store(temporaryDirectory())
        XCTAssertEqual(settings.set("desktopPanelOriginX", .number(-1280)), .changed)
        XCTAssertEqual(settings.value("desktopPanelOriginX"), .number(-1280))
        XCTAssertEqual(settings.set("desktopPanelOriginX", .null), .changed)
        XCTAssertEqual(settings.value("desktopPanelOriginX"), .null)
    }

    func testLaunchAtLoginTurnedOffStaysOff() throws {
        let folder = temporaryDirectory()
        try Data(#"{"launchAtLogin":false}"#.utf8).write(to: folder.appendingPathComponent("settings.json"))
        var settings = store(folder)
        XCTAssertFalse(settings.bool(SettingKey.launchAtLogin))
        XCTAssertEqual(settings.set("launchAtLogin", .bool(true)), .changed)
        XCTAssertEqual(settings.set("launchAtLogin", .bool(false)), .changed)
        XCTAssertFalse(store(folder).bool(SettingKey.launchAtLogin))
    }

    func testPanelMinimizedIsABool() {
        var settings = store(temporaryDirectory())
        XCTAssertEqual(settings.set("panelMinimized", .number(1)), .rejected)
        XCTAssertEqual(settings.set("panelMinimized", .bool(true)), .changed)
        XCTAssertTrue(settings.bool(SettingKey.panelMinimized))
    }

    func testTheLastEnabledProviderCannotBeTurnedOff() {
        var settings = store(temporaryDirectory())
        XCTAssertEqual(settings.set("providerEnabled.openai", .bool(false)), .changed)
        XCTAssertEqual(settings.set("providerEnabled.claude", .bool(false)), .rejected)
        XCTAssertEqual(settings.enabledProviders, [.claude])
    }

    func testAProviderFlagIsStoredEvenWhenItEqualsTheDefault() {
        let folder = temporaryDirectory()
        var settings = store(folder)
        XCTAssertEqual(settings.storedProviderFlags, [:])
        XCTAssertEqual(settings.set("providerEnabled.claude", .bool(true)), .unchanged)
        XCTAssertEqual(settings.set("providerEnabled.xai", .bool(false)), .unchanged)
        XCTAssertEqual(store(folder).storedProviderFlags, [.claude: true, .xai: false])
        settings.storeAutomaticProviderFlags([.openai: false])
        XCTAssertEqual(store(folder).storedProviderFlags, [.claude: true, .openai: false, .xai: false])
        XCTAssertEqual(store(folder).enabledProviders, [.claude])
    }

    func testAnAutomaticFlagIsKeptApartFromTheUsersChoice() {
        let folder = temporaryDirectory()
        var settings = store(folder)
        settings.storeAutomaticProviderFlags([.claude: true, .openai: false, .xai: false])
        XCTAssertEqual(store(folder).chosenProviderFlags, [:])
        XCTAssertEqual(settings.set("providerEnabled.openai", .bool(false)), .unchanged)
        XCTAssertEqual(settings.set("providerEnabled.xai", .bool(true)), .changed)
        XCTAssertEqual(store(folder).chosenProviderFlags, [.openai: false, .xai: true])
        XCTAssertEqual(settings.set("providerAutomatic.xai", .bool(true)), .rejected)
        XCTAssertNil(settings.values["providerAutomatic.claude"])
    }

    func testRefusingToTurnOffTheLastProviderIsNoChoice() {
        var settings = store(temporaryDirectory())
        settings.storeAutomaticProviderFlags([.claude: true, .openai: false, .xai: false])
        XCTAssertEqual(settings.set("providerEnabled.claude", .bool(false)), .rejected)
        XCTAssertEqual(settings.chosenProviderFlags, [:])
    }

    func testAlertStateIsSavedAndACorruptFileStartsEmpty() throws {
        let folder = temporaryDirectory()
        let url = folder.appendingPathComponent("alert_state.json")
        let store = AlertStateStore(fileURL: url)
        XCTAssertEqual(store.load(), NotificationState())
        store.save(NotificationState(fired: ["claude#session#warning": 1000], firedThresholds: ["claude#session#warning": 65]))
        XCTAssertEqual(store.load().fired["claude#session#warning"], 1000)
        try Data("garbage".utf8).write(to: url)
        XCTAssertEqual(store.load(), NotificationState())
    }
}
