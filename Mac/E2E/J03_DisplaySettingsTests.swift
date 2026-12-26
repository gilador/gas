import XCTest

final class J03_DisplaySettingsTests: GasTestCase {
    func testJ03_DisplaySettingsChangeThePopup() throws {
        try gas.launch()
        gas.closePrivacyNotice()

        gas.openPopup()
        gas.wait("Claude's session shows 28% left") { self.sessionPercent == 28 }
        let countdown = resetWording
        XCTAssertFalse(countdown.isEmpty, "Claude's session has no reset line")

        gas.openSettings()
        gas.setToggle(Ids.usageDisplay, false)
        gas.openPopup()
        gas.wait("Claude's session shows 72% used with Show remaining off") { self.sessionPercent == 72 }
        XCTAssertEqual(resetWording, countdown, "Show remaining changed the reset line")

        gas.openSettings()
        gas.setToggle(Ids.usageDisplay, true)
        gas.setToggle(Ids.showResetCountdown, false)
        gas.openPopup()
        gas.wait("Claude's session shows 28% left again") { self.sessionPercent == 28 }
        gas.wait("the reset line shows a time of day with Show time left off") {
            !self.resetWording.isEmpty && self.resetWording != countdown
        }

        gas.openSettings()
        gas.setToggle(Ids.showResetCountdown, true)
        gas.openPopup()
        gas.wait("the reset line counts down again") { self.resetWording == countdown }
    }

    private var sessionPercent: Int? { gas.percent("claude", "session") }

    /// Without its digits, because the countdown also changes by itself every minute.
    private var resetWording: String { gas.text(Ids.limitReset("claude", "session")).filter { !$0.isNumber } }
}
