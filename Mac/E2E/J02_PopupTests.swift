import XCTest

final class J02_PopupTests: GasTestCase {
    private let percentUsed = [
        ("claude", "session", 72), ("claude", "weekly_all", 41),
        ("openai", "session", 91), ("openai", "weekly_all", 88),
        ("xai", "monthly", 23),
        ("gemini", "session", 18), ("gemini", "weekly_all", 52)
    ]

    func testJ02_PopupShowsUsageAndRefreshes() throws {
        try gas.launch()
        gas.closePrivacyNotice()
        gas.openPopup()
        gas.waitUntilShown(Ids.popupDevBuild, inside: Ids.popup)

        for provider in GasApp.providers {
            gas.waitUntilShown(Ids.popupProvider(provider), inside: Ids.popup)
        }
        let tops = GasApp.providers.map { gas.element(Ids.popupProvider($0)).frame.minY }
        XCTAssertTrue(zip(tops, tops.dropFirst()).allSatisfy { $0 < $1 }, "providers out of order: \(tops)")

        for (provider, limit, used) in percentUsed {
            let value = Ids.limitValue(provider, limit)
            gas.waitUntilShown(value, inside: Ids.popup)
            // A fresh install shows what is left.
            XCTAssertEqual(gas.percent(provider, limit), 100 - used, value)

            let reset = Ids.limitReset(provider, limit)
            gas.waitUntilShown(reset, inside: Ids.popup)
            XCTAssertFalse(gas.text(reset).isEmpty, reset)
        }

        gas.waitUntilShown(Ids.popupUpdated, inside: Ids.popup)
        let before = try XCTUnwrap(gas.updatedAt(), "no fetch time in '\(gas.text(Ids.popupUpdated))'")
        gas.click(Ids.popupRefresh)
        gas.wait("Refresh changes the update time") { self.gas.updatedAt().map { $0 > before } ?? false }
    }
}
