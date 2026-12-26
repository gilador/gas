import XCTest
@testable import UsageCore

final class DebugUpdateTests: XCTestCase {
    private func parse(_ value: String, isDebug: Bool = true) -> DebugUpdate? {
        DebugUpdate.parse(environment: ["GAS_DEBUG_UPDATE": value], isDebug: isDebug)
    }

    func testVersionAlone() {
        XCTAssertEqual(parse("9.9.9"), DebugUpdate(version: AppVersion("9.9.9")!, phase: ""))
        XCTAssertEqual(parse("9.9.9:"), DebugUpdate(version: AppVersion("9.9.9")!, phase: ""))
    }

    func testVersionAndPhase() {
        XCTAssertEqual(parse("9.9.9:downloading"), DebugUpdate(version: AppVersion("9.9.9")!, phase: "downloading"))
        XCTAssertEqual(parse("9.9.9:exploded")?.phase, "exploded")
    }

    func testABadVersionIsNothing() {
        XCTAssertNil(parse("soon"))
        XCTAssertNil(parse(""))
        XCTAssertNil(parse(":available"))
        XCTAssertNil(DebugUpdate.parse(environment: [:], isDebug: true))
    }

    func testOnlySeparatorsIsNothing() {
        XCTAssertNil(parse(":"))
        XCTAssertNil(parse("::"))
    }

    func testReleaseBuildIsNothing() {
        XCTAssertNil(parse("9.9.9", isDebug: false))
        XCTAssertNil(parse("9.9.9:available", isDebug: false))
    }
}
