#if !os(Windows)
import XCTest
@testable import UsageCore

final class ProcessRunnerTests: XCTestCase {
    func testTheGivenEnvironmentReachesTheChild() async {
        let output = await ProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/env"), arguments: [],
                                             timeout: 10, captureOutput: true,
                                             environment: ["PATH": "/gas-test/bin:/usr/bin"])
        XCTAssertEqual(output.exitCode, 0)
        XCTAssertTrue(output.output.contains("PATH=/gas-test/bin:/usr/bin"))
    }
}
#endif
