import AppKit
import XCTest

/// The app under test, on demo data, with its own state folder and settings.
@MainActor
final class GasApp {
    static let timeout: TimeInterval = 10
    static let providers = ["claude", "openai", "xai", "gemini"]

    let app = XCUIApplication()
    private var stateFolder: URL?

    @discardableResult
    func launch(fresh: Bool = true, environment: [String: String] = [:]) throws -> XCUIApplication {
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
        app.launchArguments = ["-desktopPanelOriginX", "40", "-desktopPanelOriginY", "200"]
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

    func openPopup() {
        click(Ids.menuBar)
        waitUntilShown(Ids.popup)
    }

    /// The first run ends with the notice, so no launch refresh is left after this.
    func closePrivacyNotice() {
        waitUntilShown(Ids.privacy)
        click(Ids.privacyClose)
        wait("the privacy notice is closed") { !self.element(Ids.privacy).exists }
    }

    func openSetup() {
        click(Ids.popupSettings)
        waitUntilShown(Ids.settings)
        let button = element(Ids.settingsSetup)
        wait("the Setup button can be clicked") {
            if button.exists && button.isHittable { return true }
            self.element(Ids.settings).scroll(byDeltaX: 0, deltaY: -80)
            return false
        }
        button.click()
        waitUntilShown(Ids.setup)
    }

    func click(_ id: String) {
        let element = element(id)
        wait("\(id) can be clicked") { element.exists && element.isEnabled && element.isHittable }
        element.click()
    }

    func waitUntilShown(_ id: String) {
        let element = element(id)
        wait("\(id) is shown") { element.exists && !element.frame.isEmpty && element.isHittable }
    }

    func waitUntilShown(_ id: String, inside container: String) {
        let element = element(id)
        let outer = self.element(container)
        wait("\(id) is shown inside \(container)") {
            element.exists && outer.exists && !element.frame.isEmpty && outer.frame.contains(element.frame)
        }
    }

    func text(_ id: String) -> String { element(id).value as? String ?? "" }

    /// The time of the last fetch the popup shows.
    func updatedAt() -> Date? {
        let updated = element(Ids.popupUpdated)
        guard updated.exists, let value = updated.value as? String else { return nil }
        return try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    func panelFrame() -> CGRect { element(Ids.panel).frame }

    static func isFullyOnAScreen(_ frame: CGRect) -> Bool {
        guard !frame.isEmpty, let primary = NSScreen.screens.first else { return false }
        return NSScreen.screens.contains { screen in
            let visible = screen.visibleFrame
            // Accessibility frames count y down from the top of the primary screen.
            return CGRect(x: visible.minX, y: primary.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
                .insetBy(dx: -1, dy: -1).contains(frame)
        }
    }

    func wait(_ what: String, until condition: @escaping @MainActor () -> Bool) {
        let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: Self.timeout)
        XCTAssertEqual(result, .completed, "not in \(Int(Self.timeout)) s: \(what)")
    }
}

@MainActor
class GasTestCase: XCTestCase {
    let gas = GasApp()

    override func setUp() async throws { continueAfterFailure = false }

    override func tearDown() async throws { gas.close() }
}
