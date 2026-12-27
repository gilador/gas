import XCTest

final class J11_ResetsTests: GasTestCase {
    /// What the badge shows for two resets and for one.
    private static let two = "1+"
    private static let one = "1"

    func testJ11_UseResetAsksFirstAndTheCountDrops() throws {
        try gas.launch(environment: ["GAS_DEBUG_RESETS": "2"])
        gas.closePrivacyNotice()
        gas.openPopup()
        gas.waitUntilShown(Ids.resets("openai"), inside: Ids.popup)
        XCTAssertEqual(gas.text(Ids.resets("openai")), Self.two, "the badge does not show two resets")

        gas.click(Ids.useReset("openai"))
        gas.waitUntilShown(Ids.dialog)
        gas.cancelDialog()
        gas.openPopup()
        gas.waitUntilShown(Ids.useReset("openai"), inside: Ids.popup)
        // The count drops only at the end of an attempt, but the button is off from its start.
        XCTAssertTrue(gas.element(Ids.useReset("openai")).isEnabled, "Cancel started to use a reset")
        XCTAssertEqual(gas.text(Ids.resets("openai")), Self.two, "Cancel changed the count")

        gas.click(Ids.useReset("openai"))
        gas.waitUntilShown(Ids.dialog)
        gas.confirmDialog()
        gas.openPopup()
        gas.wait("one reset is left after a yes") { self.gas.text(Ids.resets("openai")) == Self.one }
    }
}
