#if os(Windows)
import XCTest
import WinSDK
@testable import UsageCore
@testable import UsageEngine

final class HiddenChildTests: XCTestCase {
    private var shell: URL { URL(fileURLWithPath: HiddenChild.systemDirectory() + "\\cmd.exe") }

    private func script(_ lines: [String], name: String = "stand-in.cmd") throws -> URL {
        let folder = temporaryDirectory().appendingPathComponent("Jo Ann (x)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data((["@echo off"] + lines).joined(separator: "\r\n").utf8 + [13, 10]).write(to: url)
        return url
    }

    /// Process ids of every running `name` that descends from this test process.
    private func descendants(named name: String) -> [DWORD] {
        let snapshot = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0)
        guard let snapshot, snapshot != INVALID_HANDLE_VALUE else { return [] }
        defer { CloseHandle(snapshot) }
        var entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        var parents: [DWORD: DWORD] = [:]
        var names: [DWORD: String] = [:]
        var more = Process32FirstW(snapshot, &entry)
        while more {
            parents[entry.th32ProcessID] = entry.th32ParentProcessID
            names[entry.th32ProcessID] = withUnsafeBytes(of: entry.szExeFile) { raw in
                String(decoding: raw.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self)
            }
            more = Process32NextW(snapshot, &entry)
        }
        let me = GetCurrentProcessId()
        return names.filter { $0.value.lowercased() == name }.keys.filter { pid in
            var current = pid
            for _ in 0..<16 {
                guard let parent = parents[current], parent != current else { return false }
                if parent == me { return true }
                current = parent
            }
            return false
        }
    }

    private func hasEnded(_ pid: DWORD) -> Bool {
        guard let handle = OpenProcess(DWORD(SYNCHRONIZE), false, pid) else { return true }
        defer { CloseHandle(handle) }
        return WaitForSingleObject(handle, 2000) == 0
    }

    func testABatchShimWhoseGrandchildHoldsTheOutputEndsAtTheDeadline() async throws {
        let stub = try script(["echo started", "cmd /c ping -n 60 127.0.0.1"])
        let started = Date()
        async let result = HiddenChild.run(executable: stub, arguments: ["auth", "status"], timeout: 1.5, captureOutput: true)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let pings = descendants(named: "ping.exe")
        let finished = await result
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertFalse(pings.isEmpty, "the stand-in started its grandchild")
        XCTAssertTrue(finished.started)
        XCTAssertTrue(finished.timedOut)
        XCTAssertNil(finished.exitCode)
        XCTAssertTrue(finished.output.contains("started"))
        XCTAssertGreaterThanOrEqual(elapsed, 1.4)
        XCTAssertLessThan(elapsed, 3.5)
        for pid in pings { XCTAssertTrue(hasEnded(pid), "ping \(pid) still runs") }
    }

    func testTheHiddenRunWithoutOutputEndsTheTreeToo() async throws {
        let stub = try script(["cmd /c ping -n 60 127.0.0.1"])
        let started = Date()
        async let result = HiddenChild.run(executable: stub, arguments: [], timeout: 1.5)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let pings = descendants(named: "ping.exe")
        let finished = await result
        XCTAssertFalse(pings.isEmpty)
        XCTAssertTrue(finished.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3.5)
        for pid in pings { XCTAssertTrue(hasEnded(pid), "ping \(pid) still runs") }
    }

    func testClosingTheJobEndsEverythingInItAsTheEnginesExitDoes() throws {
        let stub = try script(["cmd /c ping -n 60 127.0.0.1"])
        let child = try XCTUnwrap(HiddenChild.start(executable: stub, arguments: [], environment: nil, captureOutput: false))
        var pings: [DWORD] = []
        let deadline = Date().addingTimeInterval(5)
        while pings.isEmpty, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            pings = descendants(named: "ping.exe")
        }
        XCTAssertFalse(pings.isEmpty)
        child.close()
        for pid in pings { XCTAssertTrue(hasEnded(pid), "ping \(pid) still runs") }
    }

    func testABatchShimReportsItsExitCodeAndOutput() async throws {
        let stub = try script(["echo arguments %*", "exit /b 3"])
        let result = await HiddenChild.run(executable: stub, arguments: ["auth", "status", "a b"], timeout: 10, captureOutput: true)
        XCTAssertTrue(result.started)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.exitCode, 3)
        XCTAssertEqual(result.output.trimmingCharacters(in: .whitespacesAndNewlines), #"arguments auth status "a b""#)
    }

    func testAnExecutableGetsItsArgumentsAndEnvironment() async {
        let result = await HiddenChild.run(executable: shell, arguments: ["/d", "/c", "echo", "%GAS_HIDDEN_TEST%"],
                                           environment: ["GAS_HIDDEN_TEST": "hello", "SystemRoot": "C:\\Windows"],
                                           timeout: 10, captureOutput: true)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.output.trimmingCharacters(in: .whitespacesAndNewlines), "hello")
        let failed = await HiddenChild.run(executable: shell, arguments: ["/d", "/c", "exit", "5"], timeout: 10)
        XCTAssertEqual(failed, HiddenRunResult(started: true, exitCode: 5, output: "", timedOut: false))
    }

    func testAMissingExecutableDoesNotStart() async {
        let result = await HiddenChild.run(executable: URL(fileURLWithPath: #"C:\gas-build\no-such-tool.exe"#), arguments: [], timeout: 1)
        XCTAssertEqual(result, HiddenRunResult(started: false, exitCode: nil, output: "", timedOut: false))
    }

    func testBatchCommandLinesQuoteWhatCmdReadsAndRefuseTheRest() throws {
        let system = #"C:\Windows\System32"#
        let plain = try XCTUnwrap(HiddenChild.commandLine(executable: #"C:\Users\Jo Ann (x)\AppData\Roaming\npm\claude.cmd"#,
                                                          arguments: ["auth", "status", "a&b", ""], systemDirectory: system))
        XCTAssertEqual(plain.application, #"C:\Windows\System32\cmd.exe"#)
        XCTAssertEqual(plain.line, #"C:\Windows\System32\cmd.exe /d /v:off /s /c ""C:\Users\Jo Ann (x)\AppData\Roaming\npm\claude.cmd" auth status "a&b" """"#)
        XCTAssertNil(HiddenChild.commandLine(executable: #"C:\100%\claude.cmd"#, arguments: [], systemDirectory: system))
        XCTAssertNil(HiddenChild.commandLine(executable: #"C:\npm\claude.CMD"#, arguments: [#"say "hi""#], systemDirectory: system))
        XCTAssertNil(HiddenChild.commandLine(executable: #"C:\npm\x.bat"#, arguments: ["a\r\nb"], systemDirectory: system))
        let exe = try XCTUnwrap(HiddenChild.commandLine(executable: #"C:\Program Files\x.exe"#, arguments: ["auth", "a b"], systemDirectory: system))
        XCTAssertEqual(exe.application, #"C:\Program Files\x.exe"#)
        XCTAssertEqual(exe.line, #""C:\Program Files\x.exe" auth "a b""#)
    }

    func testTheEnvironmentBlockIsSortedAndDoublyTerminated() {
        XCTAssertEqual(HiddenChild.environmentBlock([:]), [0, 0])
        let block = HiddenChild.environmentBlock(["b": "2", "A": "1", "=C:": "x"])
        XCTAssertEqual(String(decoding: block, as: UTF16.self), "A=1\u{0}b=2\u{0}\u{0}")
    }
}
#endif
