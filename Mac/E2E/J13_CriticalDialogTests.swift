import XCTest

final class J13_CriticalDialogTests: GasTestCase {
    func testJ13_RefreshFinishesWhileTheCriticalDialogIsOpen() throws {
        try gas.launch(environment: ["GAS_DEBUG_CRITICAL": "1"])
        gas.waitUntilShown(Ids.dialog)
        // It ends the launch refreshes. The card covers it, so it cannot be clicked, and it stays open.
        gas.wait("the privacy notice is there") { self.gas.element(Ids.privacy).exists }

        gas.openPopup()
        gas.wait("the popup shows an update time") { self.gas.updatedAt() != nil }
        let before = try XCTUnwrap(gas.updatedAt(), "the popup shows no update time")
        XCTAssertTrue(gas.element(Ids.dialog).exists, "the critical dialog closed when the popup opened")

        gas.click(Ids.popupRefresh)
        gas.wait("Refresh changes the update time while the critical dialog is open") {
            self.gas.updatedAt().map { $0 > before } ?? false
        }
        gas.waitUntilShown(Ids.dialog)
    }
}
