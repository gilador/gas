import XCTest

final class J14_MenuBarSizeTests: GasTestCase {
    func testJ14_LargerMenuBarSizeMakesTheItemWider() throws {
        try gas.launch()
        gas.closePrivacyNotice()
        gas.openSettings()
        let before = gas.settledFrame(Ids.menuBar, "the menu bar item is there")

        let slider = gas.slider(Ids.menuBarFontSize)
        gas.bringIntoSettings(slider, Ids.menuBarFontSize)
        slider.adjust(toNormalizedSliderPosition: 1)
        _ = gas.settledFrame(Ids.menuBar, "the menu bar item is wider at the largest size") { $0.width > before.width + 1 }
    }
}
