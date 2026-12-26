import XCTest
@testable import UsageCore

final class DemoRunTests: XCTestCase {
    private let temporary = URL(fileURLWithPath: "/tmp/demo-run-tests", isDirectory: true)

    private func resolve(_ environment: [String: String], isDebug: Bool = true) -> DemoRun {
        DemoRun.resolve(environment: environment, isDebug: isDebug, temporaryDirectory: temporary)
    }

    func testReleaseBuildIgnoresTheEnvironment() {
        let run = resolve(["GAS_DEBUG_DEMO": "1", "GAS_STATE_DIR": "/tmp/state"], isDebug: false)
        XCTAssertFalse(run.isOn)
        XCTAssertNil(run.storage)
    }

    func testDemoWithoutAFolderUsesATemporaryOne() throws {
        let run = resolve(["GAS_DEBUG_DEMO": "1"])
        XCTAssertTrue(run.isOn)
        XCTAssertEqual(run.storage?.path, temporary.appendingPathComponent("gas-demo").path)

        let standard = DemoRun.resolve(environment: ["GAS_DEBUG_DEMO": "1"], isDebug: true)
        let support = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        XCTAssertFalse(try XCTUnwrap(standard.storage).path.hasPrefix(support.path))
    }

    func testStateDirAloneMovesStorage() {
        let run = resolve(["GAS_STATE_DIR": "/tmp/state"])
        XCTAssertFalse(run.isOn)
        XCTAssertEqual(run.storage?.path, "/tmp/state")

        let demo = resolve(["GAS_DEBUG_DEMO": "1", "GAS_STATE_DIR": "/tmp/state"])
        XCTAssertTrue(demo.isOn)
        XCTAssertEqual(demo.storage?.path, "/tmp/state")
    }

    func testEmptyValuesAreOff() {
        XCTAssertEqual(resolve([:]), resolve(["GAS_DEBUG_DEMO": "", "GAS_STATE_DIR": ""]))
        XCTAssertFalse(resolve(["GAS_DEBUG_DEMO": ""]).isOn)
        XCTAssertNil(resolve(["GAS_STATE_DIR": ""]).storage)
    }
}
