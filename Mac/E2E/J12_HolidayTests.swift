import XCTest

final class J12_HolidayTests: GasTestCase {
    func testJ12_HolidayDecorationFollowsItsSetting() throws {
        try gas.launch(environment: ["GAS_DEBUG_THEME": "christmas"])
        gas.closePrivacyNotice()
        gas.waitUntilShown(Ids.panel)
        let decoration = gas.element(Ids.panelHoliday)
        gas.wait("the decoration sits on the panel") {
            decoration.exists && !decoration.frame.isEmpty && decoration.frame.intersects(self.gas.panelFrame())
        }

        gas.openSettings()
        gas.setToggle(Ids.holidayDecoration, false)
        gas.waitUntilGone(Ids.panelHoliday, "the decoration goes away with its setting")
        gas.waitUntilShown(Ids.panel)
    }
}
