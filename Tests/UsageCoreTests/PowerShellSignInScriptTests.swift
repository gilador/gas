import XCTest
@testable import UsageCore
#if os(Windows)
import WinSDK
#endif

final class PowerShellSignInScriptTests: XCTestCase {
    static let awkward = [
        #"C:\Users\Jo Ann\AppData\Local\gas\claude.exe"#,
        #"C:\Users\o'neil\x’y‘z\claude.exe"#,
        #"C:\a "quoted" b\claude.exe"#,
        #"C:\$env:USERNAME\$(Get-Date)\`n`$x\claude.exe"#,
        #"C:\semi;colon & amp (paren)\%PATH%\claude.cmd"#,
        #"C:\Users\Zoë\日本\claude.exe"#,
        "'", "''", ""
    ]

    func testScriptRunsTheLoginCommandAndWritesTheMarkerOnlyOnSuccess() {
        let text = PowerShellSignInScript.text(for: .claude, executable: #"C:\Users\me\.local\bin\claude.exe"#,
                                               marker: #"C:\Users\me\AppData\Local\gas\sign-in\sign-in-claude.done"#)
        XCTAssertEqual(text, [
            "Clear-Host",
            "Write-Host 'Signing in to Claude Code…'",
            #"& 'C:\Users\me\.local\bin\claude.exe' 'auth' 'login' '--claudeai'"#,
            #"if ($LASTEXITCODE -eq 0) { [System.IO.File]::WriteAllText('C:\Users\me\AppData\Local\gas\sign-in\sign-in-claude.done', '') }"#,
            "Write-Host 'You can close this window.'",
            "try { [void](Read-Host) } catch { }",
            ""
        ].joined(separator: "\r\n"))
        XCTAssertTrue(PowerShellSignInScript.text(for: .codex, executable: #"C:\codex.exe"#, marker: #"C:\m.done"#)
            .contains("\r\n& 'C:\\codex.exe' 'login'\r\n"))
    }

    func testGeminiSignsInWithAgyLoginOrByStartingGemini() {
        let marker = #"C:\m.done"#
        let agy = PowerShellSignInScript.text(for: .gemini, executable: #"C:\Tools\agy.exe"#, marker: marker)
        XCTAssertTrue(agy.contains("\r\nWrite-Host 'Signing in to Antigravity CLI…'\r\n& 'C:\\Tools\\agy.exe' 'login'\r\n"), agy)
        let gemini = PowerShellSignInScript.text(for: .gemini, executable: #"C:\Users\me\AppData\Roaming\npm\gemini.cmd"#,
                                                 marker: marker)
        XCTAssertTrue(gemini.contains("\r\nWrite-Host 'Signing in to Gemini CLI…'\r\n& 'C:\\Users\\me\\AppData\\Roaming\\npm\\gemini.cmd'\r\n"),
                      gemini)
    }

    func testQuotingDoublesEverySingleQuoteKindAndNothingElse() {
        XCTAssertEqual(PowerShellSignInScript.quoted(#"C:\Program Files\claude.exe"#), #"'C:\Program Files\claude.exe'"#)
        XCTAssertEqual(PowerShellSignInScript.quoted("o'neil"), "'o''neil'")
        XCTAssertEqual(PowerShellSignInScript.quoted("a’b‘c‚d‛e"), "'a’’b‘‘c‚‚d‛‛e'")
        XCTAssertEqual(PowerShellSignInScript.quoted(#"$x `n "q" ; & ( )"#), #"'$x `n "q" ; & ( )'"#)
        XCTAssertEqual(PowerShellSignInScript.quoted(""), "''")
        XCTAssertEqual(PowerShellSignInScript.quoted("'"), "''''")
    }

    func testScriptDataStartsWithAByteOrderMark() {
        let data = PowerShellSignInScript.data(for: .codex, executable: #"C:\Zoë\codex.exe"#, marker: #"C:\m.done"#)
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(String(decoding: data.dropFirst(3), as: UTF8.self),
                       PowerShellSignInScript.text(for: .codex, executable: #"C:\Zoë\codex.exe"#, marker: #"C:\m.done"#))
    }

    #if os(Windows)
    private var powerShell: URL { CLITool.windowsPowerShell(environment: ProcessInfo.processInfo.environment) }

    private func runPowerShell(file: URL) throws -> Int32 {
        let process = Process()
        process.executableURL = powerShell
        process.arguments = ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", file.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func makeDirectory(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PowerShellSignInScriptTests-\(UUID().uuidString)", isDirectory: true)
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return directory
    }

    func testPowerShellReadsQuotedTextBackUnchanged() throws {
        let directory = try makeDirectory("quoting")
        let output = directory.appendingPathComponent("out.txt")
        let values = Self.awkward.filter { !$0.isEmpty }
        let joined = values.map(PowerShellSignInScript.quoted).joined(separator: ", ")
        let script = "[System.IO.File]::WriteAllText(\(PowerShellSignInScript.quoted(output.path)), (@(\(joined)) -join [char]10), [System.Text.UTF8Encoding]::new($false))\r\n"
        let file = directory.appendingPathComponent("quote.ps1")
        try (Data([0xEF, 0xBB, 0xBF]) + Data(script.utf8)).write(to: file)
        XCTAssertEqual(try runPowerShell(file: file), 0)
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), values.joined(separator: "\n"))
    }

    func testTheScriptWritesTheMarkerOnlyWhenTheLoginSucceeds() throws {
        let directory = try makeDirectory("Jo Ann o'neil’s $x `y; & (z) %gas_unset% Zoë 日本")
        for (exitCode, created) in [(0, true), (1, false)] {
            let tool = directory.appendingPathComponent("tool \(exitCode).cmd")
            try "@exit /b \(exitCode)\r\n".write(to: tool, atomically: true, encoding: .utf8)
            let marker = directory.appendingPathComponent("sign-in \(exitCode).done")
            let script = directory.appendingPathComponent("sign-in \(exitCode).ps1")
            try PowerShellSignInScript.data(for: .codex, executable: tool.path, marker: marker.path).write(to: script)
            XCTAssertEqual(try runPowerShell(file: script), 0)
            XCTAssertEqual(FileManager.default.fileExists(atPath: marker.path), created, "exit \(exitCode)")
        }
    }

    func testWithoutTheByteOrderMarkANonASCIIPathBreaks() throws {
        if GetACP() == 65001 { throw XCTSkip("This PC reads files as UTF-8 by default") }
        let directory = try makeDirectory("Zoë 日本")
        let tool = directory.appendingPathComponent("tool.cmd")
        try "@exit /b 0\r\n".write(to: tool, atomically: true, encoding: .utf8)
        let marker = directory.appendingPathComponent("done")
        let script = directory.appendingPathComponent("plain.ps1")
        try Data(PowerShellSignInScript.text(for: .codex, executable: tool.path, marker: marker.path).utf8).write(to: script)
        _ = try runPowerShell(file: script)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }
    #endif
}
