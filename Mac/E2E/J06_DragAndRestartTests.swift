import XCTest

final class J06_DragAndRestartTests: GasTestCase {
    /// Above the panel there is also the holiday decoration, which stays on the screen too.
    private static let roomAbove: CGFloat = 40

    func testJ06_PanelDragsAndKeepsItsPlaceAfterARestart() throws {
        try gas.launch()
        gas.closePrivacyNotice()
        let before = gas.settledFrame(Ids.panel, "the panel is on the screen", where: GasApp.isFullyOnAScreen)
        let move = try XCTUnwrap(Self.move(for: before), "no room on the screen to drag the panel from \(before)")

        // An icon near the middle: the panel drags from anywhere, not only from its handle.
        let icon = gas.element(Ids.panelProvider("openai"))
        gas.waitUntilShown(Ids.panelProvider("openai"), inside: Ids.panel)
        let start = icon.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // press(forDuration:thenDragTo:) never reaches the panel.
        start.click(forDuration: 0.5, thenDragTo: start.withOffset(move), withVelocity: 120, thenHoldForDuration: 0.5)

        let dropped = gas.settledFrame(Ids.panel, "the panel moves with a drag on an icon") { $0.origin != before.origin }
        // The app starts the drag from a pointer position that can be a moment newer than the event, so the panel slips by a few points.
        XCTAssertEqual(dropped.minX - before.minX, move.dx, accuracy: 10, "the panel did not follow the pointer sideways, from \(before) to \(dropped)")
        XCTAssertEqual(dropped.minY - before.minY, move.dy, accuracy: 10, "the panel did not follow the pointer up or down, from \(before) to \(dropped)")

        gas.quit()
        try gas.launch(fresh: false, placesPanel: false)
        let restarted = gas.settledFrame(Ids.panel, "the panel is back at its size after a restart") {
            abs($0.width - dropped.width) <= 1 && abs($0.height - dropped.height) <= 1
        }
        XCTAssertEqual(restarted.minX, dropped.minX, accuracy: 2, "the panel is not where it was before the restart")
        XCTAssertEqual(restarted.minY, dropped.minY, accuracy: 2, "the panel is not where it was before the restart")
    }

    private static func move(for frame: CGRect) -> CGVector? {
        guard let screen = GasApp.visibleScreens().first(where: { $0.insetBy(dx: -1, dy: -1).contains(frame) }) else { return nil }
        return [CGVector(dx: 200, dy: 100), CGVector(dx: 200, dy: -100)].first { move in
            let target = frame.offsetBy(dx: move.dx, dy: move.dy)
            return screen.contains(target) && target.minY - roomAbove >= screen.minY
        }
    }
}
