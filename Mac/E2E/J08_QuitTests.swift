import XCTest

final class J08_QuitTests: GasTestCase {
    func testJ08_QuitAsksFirst() throws {
        try gas.launch()
        gas.closePrivacyNotice()

        gas.openPopup()
        gas.click(Ids.popupQuit)
        gas.waitUntilShown(Ids.dialog)
        gas.cancelDialog()
        XCTAssertNotEqual(gas.app.state, .notRunning, "gas quit after Cancel")

        // The popup opens again, so gas still answers.
        let confirmed = gas.quit()
        XCTAssertLessThanOrEqual(Date().timeIntervalSince(confirmed), 5, "gas took more than 5 s to quit")
    }
}
