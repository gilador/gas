import XCTest
import Foundation
@testable import UsageCore

final class PanelPlacementTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let normal = CGSize(width: 44, height: 498)
    private let minimized = CGSize(width: 44, height: 232)
    private let horizontal = CGSize(width: 300, height: 50)
    private let hat = PanelOverhang(top: 24, left: 12, bottom: 0, right: 0)

    func testShrinkingKeepsTheTopRightCorner() {
        let placement = PanelPlacement(topRight: CGPoint(x: 600, y: 700), size: minimized, overhang: .none, in: visible)
        XCTAssertEqual(placement.frame, CGRect(x: 556, y: 468, width: 44, height: 232))
        XCTAssertEqual(placement.home, CGPoint(x: 556, y: 468))
        XCTAssertEqual(placement.topRight, CGPoint(x: 600, y: 700))
    }

    func testALayoutFlipGrowsToTheLeftOfTheTopRightCorner() {
        let placement = PanelPlacement(topRight: CGPoint(x: 600, y: 700), size: horizontal, overhang: .none, in: visible)
        XCTAssertEqual(placement.frame, CGRect(x: 300, y: 650, width: 300, height: 50))
    }

    func testGrowingPastTheBottomMovesTheHomeUp() {
        let placement = PanelPlacement(topRight: CGPoint(x: 600, y: 300), size: normal, overhang: .none, in: visible)
        XCTAssertEqual(placement.frame, CGRect(x: 556, y: 0, width: 44, height: 498))
        XCTAssertEqual(placement.home, CGPoint(x: 556, y: 0))
        XCTAssertEqual(placement.topRight, CGPoint(x: 600, y: 498))
    }

    func testTheHatPushesTheFrameButNotTheHome() {
        let placement = PanelPlacement(topRight: CGPoint(x: 44, y: 800), size: minimized, overhang: hat, in: visible)
        XCTAssertEqual(placement.home, CGPoint(x: 0, y: 568))
        XCTAssertEqual(placement.frame, CGRect(x: 12, y: 544, width: 44, height: 232))
        XCTAssertEqual(placement.topRight, CGPoint(x: 44, y: 800))
    }

    func testMinimizingAndRestoringUnderTheHatReturnsToTheSameFrame() {
        let start = PanelPlacement(home: CGPoint(x: 0, y: 302), size: normal, overhang: hat, in: visible)
        let small = PanelPlacement(topRight: start.topRight, size: minimized, overhang: hat, in: visible)
        let back = PanelPlacement(topRight: small.topRight, size: normal, overhang: hat, in: visible)
        XCTAssertEqual(small.frame.maxY, start.frame.maxY)
        XCTAssertEqual(back, start)
    }

    func testAHomeWithoutTheHatIsNotClamped() {
        let placement = PanelPlacement(home: CGPoint(x: -20, y: 700), size: minimized, overhang: .none, in: visible)
        XCTAssertEqual(placement.frame, CGRect(x: -20, y: 700, width: 44, height: 232))
    }

    func testWithoutAScreenNothingIsFitted() {
        let placement = PanelPlacement(topRight: CGPoint(x: 10, y: 100), size: minimized, overhang: hat, in: nil)
        XCTAssertEqual(placement.frame, CGRect(x: -34, y: -132, width: 44, height: 232))
        XCTAssertEqual(placement.home, placement.frame.origin)
    }
}
