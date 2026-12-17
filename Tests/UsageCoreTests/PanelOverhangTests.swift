import XCTest
import Foundation
@testable import UsageCore

final class PanelOverhangTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let size = CGSize(width: 44, height: 280)

    func testDecorationAboveAndLeftOfTheCornerOverhangsOnlyThere() {
        let overhang = PanelOverhang(decoration: CGRect(x: -12, y: -24, width: 40, height: 36), panelSize: size)
        XCTAssertEqual(overhang, PanelOverhang(top: 24, left: 12, bottom: 0, right: 0))
    }

    func testDecorationWiderOrTallerThanThePanelOverhangsRightAndBelow() {
        let overhang = PanelOverhang(decoration: CGRect(x: -5, y: -10, width: 60, height: 30), panelSize: CGSize(width: 40, height: 16))
        XCTAssertEqual(overhang, PanelOverhang(top: 10, left: 5, bottom: 4, right: 15))
    }

    func testDecorationInsideThePanelHasNoOverhang() {
        XCTAssertEqual(PanelOverhang(decoration: CGRect(x: 2, y: 2, width: 10, height: 10), panelSize: size), .none)
    }

    func testWithoutOverhangTheFitIsThePlainScreenClamp() {
        XCTAssertEqual(PanelOverhang.none.fit(CGPoint(x: -30, y: 700), size: size, in: visible), CGPoint(x: 0, y: 520))
        XCTAssertEqual(PanelOverhang.none.fit(CGPoint(x: 990, y: -5), size: size, in: visible), CGPoint(x: 956, y: 0))
        XCTAssertEqual(PanelOverhang.none.fit(CGPoint(x: 300, y: 200), size: size, in: visible), CGPoint(x: 300, y: 200))
    }

    func testFlushTopLeftIsPushedDownAndRightByTheOverhang() {
        let overhang = PanelOverhang(top: 24, left: 12, bottom: 0, right: 0)
        XCTAssertEqual(overhang.fit(CGPoint(x: 0, y: 520), size: size, in: visible), CGPoint(x: 12, y: 496))
    }

    func testOverhangKeepsRightAndBottomLimitsWhenItHasNone() {
        let overhang = PanelOverhang(top: 24, left: 12, bottom: 0, right: 0)
        XCTAssertEqual(overhang.fit(CGPoint(x: 990, y: -5), size: size, in: visible), CGPoint(x: 956, y: 0))
    }

    func testOverhangOnAllSides() {
        let overhang = PanelOverhang(top: 10, left: 5, bottom: 4, right: 15)
        XCTAssertEqual(overhang.fit(CGPoint(x: 990, y: -5), size: size, in: visible), CGPoint(x: 941, y: 4))
    }

    func testAPositionAlreadyClearOfTheEdgesIsKept() {
        let overhang = PanelOverhang(top: 24, left: 12, bottom: 0, right: 0)
        XCTAssertEqual(overhang.fit(CGPoint(x: 300, y: 200), size: size, in: visible), CGPoint(x: 300, y: 200))
    }

    func testOffsetVisibleFrame() {
        let screen = CGRect(x: -1440, y: 100, width: 1440, height: 875)
        let overhang = PanelOverhang(top: 24, left: 12, bottom: 0, right: 0)
        XCTAssertEqual(overhang.fit(CGPoint(x: -1500, y: 900), size: size, in: screen), CGPoint(x: -1428, y: 671))
    }
}
