import XCTest

final class J10_UpdateTests: GasTestCase {
    func testJ10_UpdateBannerShowsEachPhase() throws {
        for phase in ["available", "downloading", "failed"] {
            try gas.launch(environment: ["GAS_DEBUG_UPDATE": "9.9.9:\(phase)"])
            gas.closePrivacyNotice()
            gas.openPopup()
            gas.waitUntilShown(Ids.popupUpdate, inside: Ids.popup)
            XCTAssertEqual(gas.text(Ids.popupUpdate), phase, "the popup shows another update phase")
        }
    }
}
