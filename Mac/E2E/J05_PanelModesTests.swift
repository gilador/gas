import XCTest

final class J05_PanelModesTests: GasTestCase {
    func testJ05_PanelModesChangeThePanelAndKeepItOnScreen() throws {
        try gas.launch()
        gas.closePrivacyNotice()
        let base = panel("the panel is a tall strip") { $0.height > $0.width }
        gas.openSettings()

        gas.setToggle(Ids.panelExtended, true)
        _ = panel("Double bars makes the panel wider") { $0.width > base.width + 1 }
        gas.setToggle(Ids.panelExtended, false)
        _ = panel("the panel is as before without Double bars") { self.sameSize($0, base) }

        gas.setToggle(Ids.panelMinimized, true)
        _ = panel("Minimized panel makes the panel shorter") { $0.height < base.height - 1 }
        let extended = gas.toggle(Ids.panelExtended)
        gas.wait("Double bars cannot be clicked while the panel is minimized") { extended.exists && !extended.isEnabled }
        gas.setToggle(Ids.panelMinimized, false)
        _ = panel("the panel is as before without Minimized panel") { self.sameSize($0, base) }

        gas.setToggle(Ids.panelHorizontal, true)
        let horizontal = panel("Horizontal panel makes the panel wider than tall") { $0.width > $0.height }

        gas.setToggle(Ids.panelExtended, true)
        // The two bars lie on top of each other here, so the panel grows in height.
        _ = panel("Double bars makes the horizontal panel taller") {
            $0.height > horizontal.height + 1 && $0.width > $0.height
        }
        gas.setToggle(Ids.panelExtended, false)
        _ = panel("the horizontal panel is as before without Double bars") { self.sameSize($0, horizontal) }

        gas.setToggle(Ids.panelMinimized, true)
        _ = panel("Minimized panel makes the horizontal panel narrower") {
            $0.width < horizontal.width - 1 && $0.width > $0.height
        }
    }

    private func panel(_ what: String, where condition: (CGRect) -> Bool) -> CGRect {
        let frame = gas.settledFrame(Ids.panel, what, where: condition)
        XCTAssertTrue(GasApp.isFullyOnAScreen(frame), "\(what), but part of it is off the screen: \(frame)")
        return frame
    }

    private func sameSize(_ one: CGRect, _ other: CGRect) -> Bool {
        abs(one.width - other.width) <= 1 && abs(one.height - other.height) <= 1
    }
}
