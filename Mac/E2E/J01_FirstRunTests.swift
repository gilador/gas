import XCTest

final class J01_FirstRunTests: GasTestCase {
    func testJ01_FirstRunWithEverythingReady() throws {
        try gas.launch()
        gas.waitUntilShown(Ids.privacy)
        XCTAssertFalse(gas.element(Ids.setup).exists, "Setup opened by itself")
        gas.closePrivacyNotice()
        XCTAssertFalse(gas.element(Ids.setup).exists, "Setup opened by itself")

        gas.waitUntilShown(Ids.panel)
        gas.wait("the panel is fully on a screen") { GasApp.isFullyOnAScreen(self.gas.panelFrame()) }

        gas.openPopup()
        gas.openSetup()
        for provider in GasApp.providers {
            gas.waitUntilShown(Ids.setupRow(provider), inside: Ids.setup)
        }
        let rows = gas.app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", Ids.setupRows))
            .allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Set(rows), Set(GasApp.providers.map(Ids.setupRow)))

        let restart = Date()
        try gas.launch(fresh: false)
        gas.openPopup()
        gas.wait("the restarted app has fetched") { self.gas.updatedAt().map { $0 > restart } ?? false }
        XCTAssertFalse(gas.element(Ids.privacy).exists, "the privacy notice came back")
        XCTAssertFalse(gas.element(Ids.setup).exists, "Setup opened by itself")
    }
}
