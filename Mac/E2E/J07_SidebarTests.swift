import XCTest

final class J07_SidebarTests: GasTestCase {
    func testJ07_SidebarScrollsToTheSectionAndKeepsItSelected() throws {
        try gas.launch()
        gas.closePrivacyNotice()
        gas.openSettings()
        gas.wait("Settings opens at general") { self.isInPage("general") }

        for section in ["about", "notifications", "general"] {
            let header = Ids.settingsSection(section)
            XCTAssertFalse(isInPage(section), "\(section) is in view before the click")
            XCTAssertFalse(isSelected(section), "\(section) is selected before the click")

            gas.click(Ids.settingsSidebar(section))
            gas.wait("the page scrolls to \(section)") { self.isInPage(section) }
            gas.wait("\(section) is selected in the sidebar") { self.isSelected(section) }
            let stopped = gas.settledFrame(header, "the page stops at \(section)")
            if section != "about" {
                let window = gas.element(Ids.settings).frame
                XCTAssertLessThan(stopped.minY - window.minY, 150, "\(section) is not at the top of the page")
            }
            XCTAssertTrue(isInPage(section), "the page scrolled past \(section)")
            XCTAssertTrue(isSelected(section), "\(section) lost its selection when the scroll ended")
        }
    }

    /// Below the title bar. A section header never reports as hittable.
    private func isInPage(_ section: String) -> Bool {
        let header = Ids.settingsSection(section)
        return gas.isInside(header, Ids.settings) && gas.element(header).frame.minY >= gas.element(Ids.settings).frame.minY + 28
    }

    /// The identifier is on the label, and the row around it is what is selected.
    private func isSelected(_ section: String) -> Bool {
        let rows = NSPredicate(format: "elementType == %lu OR elementType == %lu",
                               XCUIElement.ElementType.outlineRow.rawValue, XCUIElement.ElementType.tableRow.rawValue)
        let row = gas.element(Ids.settings).descendants(matching: .any).matching(rows)
            .containing(.any, identifier: Ids.settingsSidebar(section)).firstMatch
        return row.exists && row.isSelected
    }
}
