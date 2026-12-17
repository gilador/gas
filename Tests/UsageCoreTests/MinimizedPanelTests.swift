import XCTest
import Foundation
@testable import UsageCore

final class MinimizedPanelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testExtendedOnlyWhenNotMinimizedWithDoubleBars() {
        XCTAssertFalse(PanelMode(minimized: false, doubleBars: false).extended)
        XCTAssertTrue(PanelMode(minimized: false, doubleBars: true).extended)
        XCTAssertFalse(PanelMode(minimized: true, doubleBars: false).extended)
        XCTAssertFalse(PanelMode(minimized: true, doubleBars: true).extended)
    }

    func testMinimizedIsKept() {
        XCTAssertTrue(PanelMode(minimized: true, doubleBars: true).minimized)
        XCTAssertFalse(PanelMode(minimized: false, doubleBars: true).minimized)
    }

    func testPillHelp() {
        XCTAssertEqual(PanelMode(minimized: false, doubleBars: false).pillHelp, "Click to minimize")
        XCTAssertEqual(PanelMode(minimized: true, doubleBars: false).pillHelp, "Click to show bars")
    }

    func testNumberIsPercentWithoutLowFuelTime() {
        let number = MinimizedNumber(percentText: "42%", lowFuelTime: nil, now: now)
        XCTAssertEqual(number.text, "42%")
        XCTAssertFalse(number.lowFuel)
    }

    func testNumberIsTimeLeftWhileLowFuel() {
        let number = MinimizedNumber(percentText: "42%", lowFuelTime: now.addingTimeInterval(80 * 60), now: now)
        XCTAssertEqual(number.text, "1h 20m")
        XCTAssertTrue(number.lowFuel)
        XCTAssertEqual(MinimizedNumber(percentText: "42%", lowFuelTime: now.addingTimeInterval(45 * 60), now: now).text, "45m")
    }

    func testNumberIsPercentWhenLowFuelTimeIsNowOrPast() {
        for offset in [0.0, -60] {
            let number = MinimizedNumber(percentText: "42%", lowFuelTime: now.addingTimeInterval(offset), now: now)
            XCTAssertEqual(number.text, "42%")
            XCTAssertFalse(number.lowFuel)
        }
    }
}
