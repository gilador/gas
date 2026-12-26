import XCTest

final class J04_ProvidersTests: GasTestCase {
    func testJ04_ProvidersTurnOffExceptTheLast() throws {
        try gas.launch()
        gas.closePrivacyNotice()
        gas.openPopup()
        check(shown: GasApp.providers)

        gas.openSettings()
        gas.setToggle(Ids.settingsProvider("xai"), false)
        gas.openPopup()
        check(shown: ["claude", "openai", "gemini"])

        gas.openSettings()
        gas.setToggle(Ids.settingsProvider("openai"), false)
        gas.setToggle(Ids.settingsProvider("gemini"), false)
        let last = gas.toggle(Ids.settingsProvider("claude"))
        gas.wait("the switch of the last provider cannot be clicked") { last.exists && !last.isEnabled }
        XCTAssertEqual(gas.isOn(last), true, "the last provider is off")

        gas.setToggle(Ids.settingsProvider("gemini"), true)
        gas.wait("Claude can be turned off again with a second provider on") { last.isEnabled }
        XCTAssertEqual(gas.isOn(last), true, "Claude went off by itself")
        gas.openPopup()
        check(shown: ["claude", "gemini"])
    }

    private func check(shown: [String]) {
        for provider in shown {
            gas.waitUntilShown(Ids.popupProvider(provider), inside: Ids.popup)
            gas.waitUntilShown(Ids.panelProvider(provider), inside: Ids.panel)
        }
        for provider in GasApp.providers where !shown.contains(provider) {
            gas.waitUntilGone(Ids.popupProvider(provider), "\(provider) is off and leaves the popup")
            gas.waitUntilGone(Ids.panelProvider(provider), "\(provider) is off and leaves the panel")
        }
    }
}
