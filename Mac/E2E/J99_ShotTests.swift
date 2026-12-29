import XCTest

final class J99_ShotTests: GasTestCase {
    func testJ99_Shot() throws {
        try gas.launch()
        gas.closePrivacyNotice()
        gas.openSettings()
        gas.click(Ids.settingsSidebar("notifications"))
        _ = gas.settledFrame(Ids.settingsSection("notifications"), "the page stops")
        let shot = XCTAttachment(screenshot: gas.element(Ids.settings).screenshot())
        shot.name = "settings"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
