import XCTest
@testable import UsageCore

final class SetupTraceTests: XCTestCase {
    func testKnownHitSkipsPathLookup() async {
        let trace = await CLILookup.run(
            known: ["/a", "/b"],
            check: { $0 == "/b" ? .usable : .missing },
            pathLookup: { XCTFail("PATH must not be asked"); return nil })
        XCTAssertEqual(trace.used, "/b")
        XCTAssertEqual(trace.steps, [
            LookupStep(source: "known", path: "/a", check: .missing),
            LookupStep(source: "known", path: "/b", check: .usable),
        ])
    }

    func testPathLinesShowWithReasons() async {
        let trace = await CLILookup.run(
            known: ["/a"],
            check: { $0.hasSuffix(".ps1") ? .skipped("not .exe or .cmd") : ($0.hasSuffix(".cmd") ? .usable : .missing) },
            pathLookup: { ["C:\\x\\codex.ps1", "", "  C:\\y\\codex.cmd  "] })
        XCTAssertEqual(Array(trace.steps.suffix(2)), [
            LookupStep(source: "PATH", path: "C:\\x\\codex.ps1", check: .skipped("not .exe or .cmd")),
            LookupStep(source: "PATH", path: "C:\\y\\codex.cmd", check: .usable),
        ])
        XCTAssertEqual(trace.used, "C:\\y\\codex.cmd")
    }

    func testNoPathResult() async {
        let trace = await CLILookup.run(known: ["/a"], check: { _ in .missing }, pathLookup: { nil })
        XCTAssertEqual(trace.steps.last, LookupStep(source: "PATH", path: "", check: .missing))
        XCTAssertNil(trace.used)
    }

    func testOutcome() {
        XCTAssertEqual(InstallOutcome.from(exitCode: nil, output: InstallText.notStarted, seconds: 0, timeout: 300), .notStarted)
        XCTAssertEqual(InstallOutcome.from(exitCode: nil, output: InstallText.timedOut, seconds: 0, timeout: 300), .timedOut)
        XCTAssertEqual(InstallOutcome.from(exitCode: 0, output: "", seconds: 5, timeout: 300), .ok)
        XCTAssertEqual(InstallOutcome.from(exitCode: nil, output: "", seconds: 299, timeout: 300), .timedOut)
        XCTAssertEqual(InstallOutcome.from(exitCode: nil, output: "", seconds: 0, timeout: 300), .notStarted)
        XCTAssertEqual(InstallOutcome.from(exitCode: 3, output: InstallText.failed, seconds: 5, timeout: 300), .failed)
    }

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("trace-\(UUID().uuidString).json")
    }

    func testInstallSurvivesReload() {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let record = InstallRecord(method: "winget", startedAt: Date(timeIntervalSince1970: 1_800_000_000), seconds: 12,
                                   exitCode: 1, outcome: .failed, shellVersion: "7.4")
        let store = SetupTraceStore()
        store.load(from: url)
        store.recordInstall(.codex, record)
        let again = SetupTraceStore()
        again.load(from: url)
        XCTAssertEqual(again.installs[.codex], record)
    }

    func testCorruptFileLoadsEmpty() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        try "not json".write(to: url, atomically: true, encoding: .utf8)
        let store = SetupTraceStore()
        store.load(from: url)
        XCTAssertTrue(store.installs.isEmpty)
        try Data().write(to: url)
        let empty = SetupTraceStore()
        empty.load(from: url)
        XCTAssertTrue(empty.installs.isEmpty)
    }
}
