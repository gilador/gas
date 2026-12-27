import XCTest

final class J07_SidebarTests: GasTestCase {
    func testJ07_SidebarScrollsToTheSectionAndKeepsItSelected() throws {
        try gas.launch()
        gas.closePrivacyNotice()
        gas.openSettings()
        gas.waitUntilShown(Ids.settingsSection("general"), inside: Ids.settings)

        for section in ["about", "notifications", "general"] {
            let header = Ids.settingsSection(section)
            XCTAssertFalse(gas.isShown(header, inside: Ids.settings), "\(section) is in view before the click")
            XCTAssertFalse(isSelected(section), "\(section) is selected before the click")

            gas.click(Ids.settingsSidebar(section))
            gas.waitUntilShown(header, inside: Ids.settings)
            gas.wait("\(section) is selected in the sidebar") { self.isSelected(section) }
            let stopped = gas.settledFrame(header, "the page stops at \(section)")
            if section != "about" {
                let window = gas.element(Ids.settings).frame
                XCTAssertLessThan(stopped.minY - window.minY, 150, "\(section) is not at the top of the page")
            }
            XCTAssertTrue(gas.isShown(header, inside: Ids.settings), "the page scrolled past \(section)")
            XCTAssertTrue(isSelected(section), "\(section) lost its selection when the scroll ended")
        }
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
