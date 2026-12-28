import XCTest

final class J15_RenewOpenAITests: GasTestCase {
    func testJ15_RenewOpenAIStaysAsChosen() throws {
        try gas.launch()
        gas.closePrivacyNotice()
        gas.openSettings()
        let renew = gas.toggle(Ids.renewOpenAIToken)
        gas.wait("OpenAI renewal starts on") { self.gas.isOn(renew) == true && renew.isEnabled }
        gas.setToggle(Ids.renewOpenAIToken, false)

        gas.quit()
        try gas.launch(fresh: false)
        gas.openSettings()
        gas.wait("OpenAI renewal is still off after a restart") { self.gas.isOn(renew) == false && renew.isEnabled }

        gas.setToggle(Ids.settingsProvider("openai"), false)
        gas.wait("OpenAI renewal cannot be switched while OpenAI is off") { renew.exists && !renew.isEnabled }
        gas.setToggle(Ids.settingsProvider("openai"), true)
        gas.setToggle(Ids.renewOpenAIToken, true)
    }
}
