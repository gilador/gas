import AppKit
import XCTest

/// The app under test, on demo data, with its own state folder and settings.
@MainActor
final class GasApp {
    nonisolated static let timeout: TimeInterval = 10
    static let providers = ["claude", "openai", "xai", "gemini"]

    let app = XCUIApplication()
    private var stateFolder: URL?

    @discardableResult
    func launch(fresh: Bool = true, placesPanel: Bool = true, environment: [String: String] = [:]) throws -> XCUIApplication {
        if fresh || stateFolder == nil {
            close()
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("gas-e2e-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            stateFolder = folder
        }
        var launchEnvironment = ["GAS_DEBUG_DEMO": "1", "GAS_STATE_DIR": stateFolder?.path ?? ""]
        if fresh { launchEnvironment["GAS_DEBUG_RESET_DEFAULTS"] = "1" }
        app.launchEnvironment = launchEnvironment.merging(environment) { _, new in new }
        // The left edge: clear of the default corner, where the developer's own panel may be, and of gas's centered windows.
        // They win over the saved position, so a test of that position goes without them.
        app.launchArguments = placesPanel ? ["-desktopPanelOriginX", "40", "-desktopPanelOriginY", "200"] : []
        app.launch()
        return app
    }

    func close() {
        if app.state != .notRunning { app.terminate() }
        if let stateFolder { try? FileManager.default.removeItem(at: stateFolder) }
        stateFolder = nil
    }

    /// Any type, because the floating panel is a dialog and not a window.
    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// A click on the menu bar item closes an open popup, and one that a click elsewhere just closed fades out first.
    func openPopup() {
        let popup = element(Ids.popup)
        var seen: Date?
        var isOpen = false
        wait("the popup stays open or closes") {
            isOpen = popup.exists
            guard isOpen else { return true }
            let since = seen ?? Date()
            seen = since
            return Date().timeIntervalSince(since) >= 0.5
        }
        if !isOpen { clickMenuBarItem() }
        waitUntilShown(Ids.popup)
    }

    /// Leaves the popup closed, so it covers nothing in Settings.
    func openSettings() {
        openPopup()
        click(Ids.popupSettings)
        waitUntilShown(Ids.settings)
        let popup = element(Ids.popup)
        let start = Date()
        var clicked = false
        wait("the popup closes for a click in Settings") {
            guard popup.exists else { return true }
            if !clicked, Date().timeIntervalSince(start) >= 0.5 {
                clicked = true
                self.element(Ids.settings).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0))
                    .withOffset(CGVector(dx: 0, dy: 12)).click()
            }
            return false
        }
    }

    /// The first run ends with the notice, so no launch refresh is left after this.
    func closePrivacyNotice() {
        waitUntilShown(Ids.privacy)
        click(Ids.privacyClose)
        wait("the privacy notice is closed") { !self.element(Ids.privacy).exists }
    }

    func openSetup() {
        openSettings()
        let button = element(Ids.settingsSetup)
        bringIntoSettings(button, Ids.settingsSetup)
        button.click()
        waitUntilShown(Ids.setup)
    }

    /// Quits as a user does, and gives the time of the click that confirmed it.
    @discardableResult
    func quit() -> Date {
        openPopup()
        click(Ids.popupQuit)
        waitUntilShown(Ids.dialog)
        return confirmDialog(quits: true)
    }

    /// The card ignores a click that comes too soon after it shows or after a menu closes, so a second one may be needed.
    @discardableResult
    func confirmDialog(quits: Bool = false) -> Date {
        let card = element(Ids.dialog)
        let button = element(Ids.dialogPrimary)
        var pressed = Date.distantPast
        var released = Date.distantPast
        wait(quits ? "gas quits after a yes" : "the dialog closes after a yes") {
            // A query fails the test once the app is gone, so its state comes first.
            if quits {
                if self.app.state == .notRunning { return true }
            } else if !card.exists {
                return true
            }
            guard Date().timeIntervalSince(released) >= 1, button.exists, button.isHittable else { return false }
            pressed = Date()
            button.click()
            released = Date()
            return false
        }
        return pressed
    }

    func cancelDialog() {
        click(Ids.dialogSecondary)
        waitUntilGone(Ids.dialog, "the dialog closes after Cancel")
    }

    /// The switch itself: the identifier may be on its label too.
    func toggle(_ id: String) -> XCUIElement { control(id, [.switch, .checkBox, .toggle]) }

    func slider(_ id: String) -> XCUIElement { control(id, [.slider]) }

    private func control(_ id: String, _ types: [XCUIElement.ElementType]) -> XCUIElement {
        let type = NSCompoundPredicate(orPredicateWithSubpredicates: types.map {
            NSPredicate(format: "elementType == %lu", $0.rawValue)
        })
        return app.descendants(matching: .any).matching(identifier: id).matching(type).firstMatch
    }

    func isOn(_ toggle: XCUIElement) -> Bool? {
        guard toggle.exists else { return nil }
        if let number = toggle.value as? NSNumber { return number.boolValue }
        switch (toggle.value as? String)?.lowercased() {
        case "1", "true", "on": return true
        case "0", "false", "off": return false
        default: return nil
        }
    }

    /// Settings has to be open.
    func setToggle(_ id: String, _ on: Bool) {
        let toggle = toggle(id)
        bringIntoSettings(toggle, id)
        wait("\(id) can be switched") { toggle.isEnabled && self.isOn(toggle) != nil }
        guard isOn(toggle) != on else { return }
        // The switch is at the right end, also when the element is as wide as its row.
        let inset = min(toggle.frame.width / 2, 19)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -inset, dy: 0)).click()
        wait("\(id) is \(on ? "on" : "off") after a click") { self.isOn(toggle) == on }
    }

    /// Scrolls either way, because the window keeps its place between two openings.
    func bringIntoSettings(_ control: XCUIElement, _ id: String) {
        let window = element(Ids.settings)
        var limit: CGFloat = 400
        var lastStep: CGFloat = 0
        var misses = 0
        var lastFrame = CGRect.null
        wait("\(id) is in view in Settings and can be clicked") {
            guard control.exists, !control.frame.isEmpty else {
                misses += 1
                window.scroll(byDeltaX: 0, deltaY: misses % 16 < 8 ? -300 : 300)
                return false
            }
            let frame = control.frame
            // Clear of the title bar and of the edge the page fades under.
            let page = window.frame.inset(top: 60, bottom: 20)
            if frame.minY >= page.minY, frame.maxY <= page.maxY {
                defer { lastFrame = frame }
                return frame == lastFrame && control.isHittable
            }
            var step = page.midY - frame.midY
            // Too far the last time: shorter steps from here.
            if step * lastStep < 0 { limit = max(limit / 2, 20) }
            step = min(max(step, -limit), limit)
            lastStep = step
            window.scroll(byDeltaX: 0, deltaY: step)
            return false
        }
    }

    func click(_ id: String) {
        let element = element(id)
        waitUntilClickable(element, id)
        element.click()
    }

    /// An element click on a menu bar item takes seconds; one at its place does not.
    private func clickMenuBarItem() {
        let item = element(Ids.menuBar)
        waitUntilClickable(item, Ids.menuBar)
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }

    private func waitUntilClickable(_ element: XCUIElement, _ id: String) {
        wait("\(id) can be clicked") { element.exists && element.isEnabled && element.isHittable }
    }

    func waitUntilShown(_ id: String) {
        let element = element(id)
        wait("\(id) is shown") { element.exists && !element.frame.isEmpty && element.isHittable }
    }

    func waitUntilShown(_ id: String, inside container: String) {
        wait("\(id) is shown inside \(container)") { self.isShown(id, inside: container) }
    }

    func isShown(_ id: String, inside container: String) -> Bool {
        let element = element(id)
        let outer = self.element(container)
        return element.exists && outer.exists && !element.frame.isEmpty && outer.frame.contains(element.frame)
    }

    func waitUntilGone(_ id: String, _ what: String) {
        let element = element(id)
        wait(what) { !element.exists }
    }

    func text(_ id: String) -> String {
        let element = element(id)
        return element.exists ? element.value as? String ?? "" : ""
    }

    /// The number the popup shows for a limit.
    func percent(_ provider: String, _ limit: String) -> Int? {
        Int(text(Ids.limitValue(provider, limit)).prefix(while: \.isNumber))
    }

    /// The time of the last fetch the popup shows.
    func updatedAt() -> Date? {
        let updated = element(Ids.popupUpdated)
        guard updated.exists, let value = updated.value as? String else { return nil }
        return try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    func panelFrame() -> CGRect { element(Ids.panel).frame }

    /// The frame once it meets the condition and nothing moves it any more.
    func settledFrame(_ id: String, _ what: String, where condition: (CGRect) -> Bool = { _ in true }) -> CGRect {
        let element = element(id)
        var last = CGRect.null
        var since = Date()
        wait(what) {
            let frame = element.exists ? element.frame : .null
            if frame != last {
                last = frame
                since = Date()
            }
            return !frame.isEmpty && condition(frame) && Date().timeIntervalSince(since) >= 0.3
        }
        return last
    }

    /// The part of each screen that windows may use. Accessibility frames count y down from the top of the primary screen.
    static func visibleScreens() -> [CGRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.map { screen in
            let visible = screen.visibleFrame
            return CGRect(x: visible.minX, y: primary.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
        }
    }

    static func isFullyOnAScreen(_ frame: CGRect) -> Bool {
        !frame.isEmpty && visibleScreens().contains { $0.insetBy(dx: -1, dy: -1).contains(frame) }
    }

    func wait(_ what: String, timeout: TimeInterval = GasApp.timeout, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("not in \(Int(timeout)) s: \(what)") }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
    }
}

private extension CGRect {
    func inset(top: CGFloat, bottom: CGFloat) -> CGRect {
        CGRect(x: minX, y: minY + top, width: width, height: max(0, height - top - bottom))
    }
}

@MainActor
class GasTestCase: XCTestCase {
    let gas = GasApp()

    override func setUp() async throws { continueAfterFailure = false }

    override func tearDown() async throws { gas.close() }
}
