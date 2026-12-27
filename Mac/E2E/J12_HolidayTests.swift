import XCTest

final class J12_HolidayTests: GasTestCase {
    func testJ12_HolidayDecorationFollowsItsSetting() throws {
        try gas.launch(environment: ["GAS_DEBUG_THEME": "christmas"])
        gas.closePrivacyNotice()
        gas.waitUntilShown(Ids.panel)
        let decoration = gas.element(Ids.panelHoliday)
        gas.wait("the hat sits on the panel's top left corner") {
            guard decoration.exists, !decoration.frame.isEmpty else { return false }
            let hat = decoration.frame
            let panel = self.gas.panelFrame()
            return hat.width < 45 && abs(hat.midX - panel.minX) < 20 && hat.minY < panel.minY && abs(hat.maxY - panel.minY) < 20
        }

        gas.openSettings()
        gas.setToggle(Ids.holidayDecoration, false)
        gas.waitUntilGone(Ids.panelHoliday, "the decoration goes away with its setting")
        gas.waitUntilShown(Ids.panel)
    }
}
