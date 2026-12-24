import XCTest
@testable import UsageCore

final class SetupTraceTests: XCTestCase {
    func testKnownHitSkipsPathLookup() async {
        let trace = await CLILookup.run(
            known: ["/a", "/b"],
            check: { $0 == "/b" ? .usable : .missing },
            pathLookup: { XCTFail("PATH must not be asked"); return .lines([]) })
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
            pathLookup: { .lines(["C:\\x\\codex.ps1", "", "  C:\\y\\codex.cmd  "]) })
        XCTAssertEqual(Array(trace.steps.suffix(2)), [
            LookupStep(source: "PATH", path: "C:\\x\\codex.ps1", check: .skipped("not .exe or .cmd")),
            LookupStep(source: "PATH", path: "C:\\y\\codex.cmd", check: .usable),
        ])
        XCTAssertEqual(trace.used, "C:\\y\\codex.cmd")
    }

    func testNoPathResult() async {
        for answer in [PathLookup.lines([]), .lines(["", "  "])] {
            let trace = await CLILookup.run(known: ["/a"], check: { _ in .missing }, pathLookup: { answer })
            XCTAssertEqual(trace.steps.last, LookupStep(source: "PATH", path: "", check: .missing))
            XCTAssertNil(trace.used)
        }
    }

    func testAFailedPathLookupIsNotNothingFound() async {
        let failed = await CLILookup.run(known: [], check: { _ in .usable }, pathLookup: { .failed(2) })
        XCTAssertEqual(failed.steps, [LookupStep(source: "PATH", path: "", check: .lookupFailed(2))])
        let unfinished = await CLILookup.run(known: [], check: { _ in .usable }, pathLookup: { .unfinished })
        XCTAssertEqual(unfinished.steps, [LookupStep(source: "PATH", path: "", check: .lookupUnfinished)])
    }

    func testEachNameIsLookedUpInOrderUntilOneIsFound() async {
        var asked: [String] = []
        let answers: [String: PathLookup] = ["agy": .failed(2), "gemini": .lines(["/x/gemini"])]
        let trace = await CLILookup.run(known: ["/a"], check: { $0 == "/x/gemini" ? .usable : .missing },
                                        names: ["agy", "gemini", "other"],
                                        pathLookup: { asked.append($0); return answers[$0] ?? .lines([]) })
        XCTAssertEqual(asked, ["agy", "gemini"])
        XCTAssertEqual(trace.used, "/x/gemini")
        XCTAssertEqual(trace.steps, [
            LookupStep(source: "known", path: "/a", check: .missing),
            LookupStep(source: "PATH", name: "agy", path: "", check: .lookupFailed(2)),
            LookupStep(source: "PATH", name: "gemini", path: "/x/gemini", check: .usable),
        ])
    }

    func testGeminisTraceCoversAgyThenGemini() async {
        let trace = await CLITool.gemini.locateTrace(home: "/h", isExecutable: { _ in false },
                                                     shellLookup: { _ in ProcessOutput(exitCode: 1, output: "") })
        XCTAssertNil(trace.used)
        XCTAssertEqual(Array(trace.steps.suffix(2)), [
            LookupStep(source: "PATH", name: "agy", path: "", check: .missing),
            LookupStep(source: "PATH", name: "gemini", path: "", check: .missing),
        ])
    }

    func testPathLookupFromExitCode() {
        XCTAssertEqual(PathLookup.from(ProcessOutput(exitCode: 0, output: "/a\n/b\n")), .lines(["/a", "/b"]))
        XCTAssertEqual(PathLookup.from(ProcessOutput(exitCode: 1, output: "INFO: Could not find files")), .lines([]))
        XCTAssertEqual(PathLookup.from(ProcessOutput(exitCode: 2, output: "ERROR")), .failed(2))
        XCTAssertEqual(PathLookup.from(ProcessOutput(exitCode: 127, output: "")), .failed(127))
        XCTAssertEqual(PathLookup.from(ProcessOutput(exitCode: nil, output: "")), .unfinished)
    }

    func testALineThatIsNotAPathIsNotKept() async {
        let alias = "alias codex='OPENAI_API_KEY=sk-FAKE-123 npx codex'"
        let mac = await CLITool.codex.locateTrace(home: "/h", isExecutable: { _ in false },
                                                  shellLookup: { _ in ProcessOutput(exitCode: 0, output: alias + "\n") })
        XCTAssertEqual(mac.steps.last, LookupStep(source: "PATH", path: "", check: .notAPath))
        let windows = await CLILookup.run(known: [], check: { CLITool.windowsCheck($0, fileExists: { _ in (true, false) }) },
                                          pathLookup: { .lines(["INFO: Could not find files for the given pattern(s)."]) })
        XCTAssertEqual(windows.steps, [LookupStep(source: "PATH", path: "", check: .notAPath)])
    }

    func testMacLocateTraceMatchesLocate() async {
        let executable: Set<String> = ["/usr/local/bin/codex"]
        let trace = await CLITool.codex.locateTrace(home: "/h", isExecutable: { executable.contains($0) },
                                                    shellLookup: { _ in ProcessOutput(exitCode: 1, output: "") })
        let url = await CLITool.codex.locate(home: "/h", isExecutable: { executable.contains($0) },
                                             shellLookup: { _ in ProcessOutput(exitCode: 1, output: "") })
        XCTAssertEqual(url, URL(fileURLWithPath: "/usr/local/bin/codex"))
        XCTAssertEqual(trace.used, "/usr/local/bin/codex")
        XCTAssertEqual(trace.steps, [
            LookupStep(source: "known", path: "/h/.local/bin/codex", check: .missing),
            LookupStep(source: "known", path: "/opt/homebrew/bin/codex", check: .missing),
            LookupStep(source: "known", path: "/usr/local/bin/codex", check: .usable),
        ])
    }

    func testMacLocateTraceFromPath() async {
        let trace = await CLITool.grok.locateTrace(home: "/h", isExecutable: { $0 == "/x/grok" },
                                                   shellLookup: { _ in ProcessOutput(exitCode: 0, output: "grok: not found\n/x/grok\n") })
        XCTAssertEqual(Array(trace.steps.suffix(2)), [
            LookupStep(source: "PATH", path: "", check: .notAPath),
            LookupStep(source: "PATH", path: "/x/grok", check: .usable),
        ])
        XCTAssertEqual(trace.used, "/x/grok")
    }

    func testWindowsCheck() {
        let files: [String: (exists: Bool, isDirectory: Bool)] = [
            "C:\\a\\codex.exe": (true, false), "C:\\a\\dir.exe": (true, true),
        ]
        let fileExists: (String) -> (exists: Bool, isDirectory: Bool) = { files[$0] ?? (false, false) }
        XCTAssertEqual(CLITool.windowsCheck("codex.exe", fileExists: fileExists), .notAPath)
        XCTAssertEqual(CLITool.windowsCheck("C:\\a\\codex.ps1", fileExists: fileExists), .skipped("not .exe or .cmd"))
        XCTAssertEqual(CLITool.windowsCheck("C:\\a\\gone.CMD", fileExists: fileExists), .missing)
        XCTAssertEqual(CLITool.windowsCheck("C:\\a\\dir.exe", fileExists: fileExists), .skipped("a folder"))
        XCTAssertEqual(CLITool.windowsCheck("C:\\a\\codex.exe", fileExists: fileExists), .usable)
    }

    func testOutcome() {
        XCTAssertEqual(InstallOutcome.from(exitCode: nil, output: InstallText.notStarted, seconds: 0, timeout: 300), .notStarted)
        XCTAssertEqual(InstallOutcome.from(exitCode: nil, output: InstallText.timedOut, seconds: 0, timeout: 300), .timedOut)
        XCTAssertEqual(InstallOutcome.from(exitCode: 0, output: "", seconds: 5, timeout: 300), .ok)
        XCTAssertEqual(InstallOutcome.from(exitCode: nil, output: "", seconds: 299, timeout: 300), .timedOut)
        XCTAssertEqual(InstallOutcome.from(exitCode: nil, output: "", seconds: 0, timeout: 300), .notStarted)
        XCTAssertEqual(InstallOutcome.from(exitCode: 3, output: InstallText.failed, seconds: 5, timeout: 300), .failed)
    }

    func testAStoppedInstallIsCancelledNotAFailedStart() {
        func outcome(_ exitCode: Int32?, _ output: String = "", cancelled: Bool = true) -> InstallOutcome {
            .from(exitCode: exitCode, output: output, seconds: 14, timeout: 300, cancelled: cancelled)
        }
        XCTAssertEqual(outcome(nil), .cancelled)
        XCTAssertEqual(outcome(nil, cancelled: false), .notStarted)
        XCTAssertEqual(outcome(nil, InstallText.notStarted), .notStarted)
        XCTAssertEqual(outcome(0), .ok)
        XCTAssertEqual(outcome(1), .failed)
    }

    func testACancelledLookupKeepsTheLastTrace() async {
        let store = SetupTraceStore()
        let good = LookupTrace(steps: [LookupStep(source: "known", path: "/a", check: .usable)], used: "/a")
        store.recordLookup(.codex, good)
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            store.recordLookup(.codex, LookupTrace(steps: [LookupStep(source: "PATH", path: "", check: .lookupUnfinished)], used: nil))
        }.value
        XCTAssertEqual(store.lookups[.codex], good)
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
