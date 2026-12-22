#if os(Windows)
import XCTest
@testable import UsageCore
@testable import UsageEngine

/// Mirrors `ProcessLineChannelTests`; the stand-in is a batch file over PowerShell, as an npm shim is one over node.
final class WindowsLineChannelTests: XCTestCase {
    private func channel(_ command: String, environment extra: [String: String] = [:]) throws -> WindowsLineChannel {
        let folder = temporaryDirectory().appendingPathComponent("Jo Ann (x)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(command.utf8).write(to: folder.appendingPathComponent("stand-in.ps1"))
        let shim = folder.appendingPathComponent("stand-in.cmd")
        let lines = ["@echo off", #"powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0stand-in.ps1""#]
        try Data((lines.joined(separator: "\r\n") + "\r\n").utf8).write(to: shim)
        let environment = ResetServices.cliEnvironment(from: ProcessInfo.processInfo.environment).merging(extra) { $1 }
        return WindowsLineChannel(executable: shim, arguments: ["app-server"], environment: environment)
    }

    private let echo = "while ($null -ne ($line = [Console]::In.ReadLine())) { [Console]::Out.WriteLine('got ' + $line) }"

    private func soon(_ seconds: TimeInterval = 20) -> Date { Date().addingTimeInterval(seconds) }

    private func expectSendFails(_ child: WindowsLineChannel) async {
        do {
            try await child.send("hello")
            XCTFail("expected an error")
        } catch {}
    }

    func testSendsAndReadsLinesWhileTheInputStaysOpen() async throws {
        let child = try channel(echo)
        for text in ["one", "two"] {
            try await child.send(text)
            let line = await child.nextLine(before: soon())
            XCTAssertEqual(line?.trimmingCharacters(in: .newlines), "got \(text)")
        }
        let started = Date()
        let nothing = await child.nextLine(before: soon(0.3))
        XCTAssertNil(nothing)
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.2)
        await child.close()
        await expectSendFails(child)
    }

    func testStandardErrorIsDropped() async throws {
        let child = try channel("[Console]::Error.WriteLine('noise'); [Console]::Out.WriteLine('answer')")
        let line = await child.nextLine(before: soon())
        XCTAssertEqual(line?.trimmingCharacters(in: .newlines), "answer")
        await child.close()
    }

    func testAChildThatEndsGivesNilAndSendThrows() async throws {
        let child = try channel("exit 0")
        let started = Date()
        let line = await child.nextLine(before: soon(60))
        XCTAssertNil(line)
        XCTAssertLessThan(Date().timeIntervalSince(started), 30)
        await expectSendFails(child)
        await child.close()
    }

    func testCloseWakesAWaitingReadAndEndsTheWholeTree() async throws {
        let child = try channel("[Console]::Out.WriteLine($PID); Start-Sleep 60")
        let line = await child.nextLine(before: soon())
        let pid = try XCTUnwrap(line.flatMap { Int32($0.trimmingCharacters(in: .newlines)) })
        let deadline = soon(60)
        let waiting = Task { await child.nextLine(before: deadline) }
        try await Task.sleep(nanoseconds: 100_000_000)
        let started = Date()
        await child.close()
        let nothing = await waiting.value
        XCTAssertNil(nothing)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        var tasks = ""
        for _ in 0..<10 {
            tasks = await HiddenChild.run(executable: URL(fileURLWithPath: HiddenChild.systemDirectory() + "\\tasklist.exe"),
                                          arguments: ["/NH", "/FI", "PID eq \(pid)"], timeout: 10, captureOutput: true).output
            if !tasks.contains("powershell") { break }
        }
        XCTAssertFalse(tasks.contains("powershell"))
        await child.close()
    }

    func testCloseLetsTheChildFinishByItself() async throws {
        let marker = temporaryDirectory().appendingPathComponent("finished.txt")
        let child = try channel("[Console]::Out.WriteLine('ready'); $null = [Console]::In.ReadToEnd(); "
                                    + "[IO.File]::WriteAllText($env:GAS_TEST_MARKER, 'x')",
                                environment: ["GAS_TEST_MARKER": SignInConsole.windowsPath(marker)])
        let line = await child.nextLine(before: soon())
        XCTAssertEqual(line?.trimmingCharacters(in: .newlines), "ready")
        await child.close()
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    }

    func testAMissingExecutableFails() async {
        let child = WindowsLineChannel(executable: URL(fileURLWithPath: #"C:\gas-build\no-such-tool.exe"#), arguments: [], environment: [:])
        let line = await child.nextLine(before: soon())
        XCTAssertNil(line)
        await expectSendFails(child)
        await child.close()
    }
}
#endif
