import XCTest

final class J09_WhatsNewTests: GasTestCase {
    func testJ09_WhatsNewOpensAndItsRowGoesAway() throws {
        try gas.launch(environment: ["GAS_DEBUG_WHATSNEW": "1"])
        gas.closePrivacyNotice()
        gas.openPopup()
        gas.waitUntilShown(Ids.popupWhatsNew, inside: Ids.popup)

        gas.click(Ids.popupWhatsNew)
        gas.waitUntilShown(Ids.whatsNew, inside: Ids.popup)
        gas.waitUntilShown(Ids.whatsNewItem(0), inside: Ids.popup)
        let latest = items()

        gas.click(Ids.whatsNewEarlier)
        gas.wait("Earlier shows older items") { self.items().isStrictSuperset(of: latest) }
        // Numbers go on from the latest items, so this is the first older one.
        gas.waitUntilShown(Ids.whatsNewItem(latest.count), inside: Ids.popup)

        gas.click(Ids.whatsNewDone)
        gas.waitUntilGone(Ids.whatsNew, "What's new closes")
        // The popup is back on the usage, so the row is gone and not only covered.
        gas.waitUntilShown(Ids.popupProvider("claude"), inside: Ids.popup)
        gas.waitUntilGone(Ids.popupWhatsNew, "the What's new row is gone after it was read")
    }

    private func items() -> Set<String> {
        Set(gas.app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "whatsnew.item."))
            .allElementsBoundByIndex.map(\.identifier))
    }
}
