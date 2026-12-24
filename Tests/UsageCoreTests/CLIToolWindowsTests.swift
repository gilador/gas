#if os(Windows)
import XCTest
@testable import UsageCore

final class CLIToolWindowsTests: XCTestCase {
    private let environment = [
        "USERPROFILE": #"C:\Users\Jo Ann"#,
        "APPDATA": #"C:\Users\Jo Ann\AppData\Roaming"#,
        "LOCALAPPDATA": #"C:\Users\Jo Ann\AppData\Local"#,
        "SystemRoot": #"D:\Win"#
    ]

    func testKnownPathsComeFirstInOrder() async {
        var asked: [String] = []
        let claude = await CLITool.claude.locateOnWindows(environment: environment, isExecutable: { path in
            asked.append(path)
            return path.hasSuffix("claude.cmd")
        }, whereLookup: { _ in XCTFail("no lookup when a known path exists"); return nil })
        XCTAssertEqual(claude?.path, URL(fileURLWithPath: #"C:\Users\Jo Ann\AppData\Roaming\npm\claude.cmd"#).path)
        XCTAssertEqual(asked, [#"C:\Users\Jo Ann\.local\bin\claude.exe"#,
                               #"C:\Users\Jo Ann\AppData\Local\Microsoft\WinGet\Links\claude.exe"#,
                               #"C:\Users\Jo Ann\AppData\Roaming\npm\claude.cmd"#])
        XCTAssertEqual(CLITool.codex.windowsKnownPaths(environment: environment),
                       [#"C:\Users\Jo Ann\AppData\Local\Programs\OpenAI\Codex\bin\codex.exe"#,
                        #"C:\Users\Jo Ann\.local\bin\codex.exe"#,
                        #"C:\Users\Jo Ann\AppData\Roaming\npm\codex.cmd"#])
    }

    func testWhereLookupTakesTheFirstAbsoluteExecutable() async {
        var looked: String?
        let output = "INFO: noise\r\nrelative\\codex.exe\r\nC:\\tools\\codex\r\nC:\\tools\\codex.cmd\r\nD:\\other\\codex.exe\r\n"
        let found = await CLITool.codex.locateOnWindows(environment: environment,
                                                        isExecutable: { [#"C:\tools\codex.cmd"#, #"D:\other\codex.exe"#].contains($0) },
                                                        whereLookup: { name in looked = name; return output })
        XCTAssertEqual(looked, "codex")
        XCTAssertEqual(found?.path, URL(fileURLWithPath: #"C:\tools\codex.cmd"#).path)
        let missing = await CLITool.claude.locateOnWindows(environment: environment, isExecutable: { _ in false },
                                                           whereLookup: { _ in nil })
        XCTAssertNil(missing)
    }

    func testGrokIsFoundInItsOwnBinFolderFirst() async {
        XCTAssertEqual(CLITool.grok.windowsKnownPaths(environment: environment), [#"C:\Users\Jo Ann\.grok\bin\grok.exe"#])
        var custom = environment
        custom["GROK_BIN_DIR"] = #"D:\tools\grok"#
        XCTAssertEqual(CLITool.grok.windowsKnownPaths(environment: custom),
                       [#"D:\tools\grok\grok.exe"#, #"C:\Users\Jo Ann\.grok\bin\grok.exe"#])
        for ignored in ["", "relative\\bin", "\\bin", "C:bin"] {
            custom["GROK_BIN_DIR"] = ignored
            XCTAssertEqual(CLITool.grok.windowsKnownPaths(environment: custom), [#"C:\Users\Jo Ann\.grok\bin\grok.exe"#], ignored)
        }
        let known = await CLITool.grok.locateOnWindows(environment: environment, isExecutable: { $0.hasSuffix(#"\.grok\bin\grok.exe"#) },
                                                       whereLookup: { _ in XCTFail("no lookup when a known path exists"); return nil })
        XCTAssertEqual(known?.path, URL(fileURLWithPath: #"C:\Users\Jo Ann\.grok\bin\grok.exe"#).path)
        var looked: String?
        let onPath = await CLITool.grok.locateOnWindows(environment: environment, isExecutable: { $0 == #"E:\bin\grok.exe"# },
                                                        whereLookup: { name in looked = name; return "E:\\bin\\grok.exe\r\n" })
        XCTAssertEqual(looked, "grok")
        XCTAssertEqual(onPath?.path, URL(fileURLWithPath: #"E:\bin\grok.exe"#).path)
    }

    func testAgyIsFoundWhereItsInstallerPutsItThenGemini() async {
        XCTAssertEqual(CLITool.gemini.windowsKnownPaths(environment: environment),
                       [#"C:\Users\Jo Ann\AppData\Local\agy\bin\agy.exe"#, #"C:\Users\Jo Ann\AppData\Roaming\npm\gemini.cmd"#])
        let both = await CLITool.gemini.locateOnWindows(environment: environment, isExecutable: { _ in true },
                                                        whereLookup: { _ in XCTFail("no lookup when a known path exists"); return nil })
        XCTAssertEqual(both?.path, URL(fileURLWithPath: #"C:\Users\Jo Ann\AppData\Local\agy\bin\agy.exe"#).path)
        var looked: [String] = []
        let agy = await CLITool.gemini.locateOnWindows(environment: environment, isExecutable: { $0 == #"E:\agy\agy.exe"# },
                                                       whereLookup: { name in
            looked.append(name)
            return name == "agy" ? "E:\\agy\\agy.exe\r\n" : nil
        })
        XCTAssertEqual(looked, ["agy"])
        XCTAssertEqual(agy?.path, URL(fileURLWithPath: #"E:\agy\agy.exe"#).path)
        looked = []
        let gemini = await CLITool.gemini.locateOnWindows(environment: environment, isExecutable: { $0 == #"E:\n\gemini.cmd"# },
                                                          whereLookup: { name in
            looked.append(name)
            return name == "gemini" ? "E:\\n\\gemini\r\nE:\\n\\gemini.cmd\r\n" : nil
        })
        XCTAssertEqual(looked, ["agy", "gemini"])
        XCTAssertEqual(gemini?.path, URL(fileURLWithPath: #"E:\n\gemini.cmd"#).path)
    }

    func testAntigravityCLIInstallsWithGooglesPowerShellInstaller() {
        XCTAssertEqual(CLITool.gemini.windowsInstaller, .powerShell(URL(string: "https://antigravity.google/cli/install.ps1")!))
        XCTAssertEqual(CLITool.gemini.windowsInstallCommand, "irm https://antigravity.google/cli/install.ps1 | iex")
        XCTAssertEqual(CLITool.gemini.windowsInstallPage.absoluteString, "https://antigravity.google/download")
        XCTAssertEqual(CLITool.gemini.windowsInstallEnvironment, [:])
    }

    func testTheTracedLookupUsesWhatThePlainLookupFinds() async {
        let codexOutput = "INFO: noise\r\nrelative\\codex.exe\r\nC:\\tools\\codex\r\nC:\\tools\\codex.cmd\r\nD:\\other\\codex.exe\r\n"
        let cases: [(CLITool, files: Set<String>, folders: Set<String>, ProcessOutput)] = [
            (.claude, [#"C:\Users\Jo Ann\AppData\Roaming\npm\claude.cmd"#], [], ProcessOutput(exitCode: 1, output: "")),
            (.codex, [#"C:\tools\codex.cmd"#, #"D:\other\codex.exe"#], [], ProcessOutput(exitCode: 0, output: codexOutput)),
            (.codex, [#"D:\other\codex.exe"#], [#"C:\tools\codex.cmd"#], ProcessOutput(exitCode: 0, output: codexOutput)),
            (.claude, [], [], ProcessOutput(exitCode: 1, output: "")),
            (.claude, [], [], ProcessOutput(exitCode: 2, output: #"C:\x\claude.exe"#)),
            (.grok, [#"C:\Users\Jo Ann\.grok\bin\grok.exe"#], [], ProcessOutput(exitCode: 1, output: "")),
            (.grok, [#"E:\bin\grok.exe"#], [], ProcessOutput(exitCode: 0, output: "E:\\bin\\grok.exe\r\n")),
            (.gemini, [#"E:\agy\agy.exe"#], [], ProcessOutput(exitCode: 0, output: "E:\\agy\\agy.exe\r\n")),
            (.gemini, [], [], ProcessOutput(exitCode: 1, output: ""))
        ]
        for (tool, files, folders, output) in cases {
            let isExecutable: (String) -> Bool = { path in
                let lower = path.lowercased()
                return (lower.hasSuffix(".exe") || lower.hasSuffix(".cmd")) && files.contains(path)
            }
            let plain = await tool.locateOnWindows(environment: environment, isExecutable: isExecutable,
                                                   whereLookup: { _ in output.exitCode == 0 ? output.output : nil })
            let trace = await tool.locateOnWindowsTrace(environment: environment,
                                                        fileExists: { (files.contains($0) || folders.contains($0), folders.contains($0)) },
                                                        whereLookup: { _ in output })
            XCTAssertEqual(trace.used.map { URL(fileURLWithPath: $0).path }, plain?.path, "\(tool) \(files)")
        }
    }

    func testGeminisTraceCoversAgyThenGemini() async {
        let trace = await CLITool.gemini.locateOnWindowsTrace(environment: environment,
                                                              fileExists: { ($0 == #"E:\n\gemini.cmd"#, false) },
                                                              whereLookup: { name in
            name == "gemini" ? ProcessOutput(exitCode: 0, output: "E:\\n\\gemini\r\nE:\\n\\gemini.cmd\r\n")
                : ProcessOutput(exitCode: 1, output: "")
        })
        XCTAssertEqual(trace.used, #"E:\n\gemini.cmd"#)
        XCTAssertEqual(trace.steps, [
            LookupStep(source: "known", path: #"C:\Users\Jo Ann\AppData\Local\agy\bin\agy.exe"#, check: .missing),
            LookupStep(source: "known", path: #"C:\Users\Jo Ann\AppData\Roaming\npm\gemini.cmd"#, check: .missing),
            LookupStep(source: "PATH", name: "agy", path: "", check: .missing),
            LookupStep(source: "PATH", name: "gemini", path: #"E:\n\gemini"#, check: .skipped("not .exe or .cmd")),
            LookupStep(source: "PATH", name: "gemini", path: #"E:\n\gemini.cmd"#, check: .usable)
        ])
    }

    func testGrokInstallsWithXAIsPowerShellInstaller() {
        XCTAssertEqual(CLITool.grok.windowsInstaller, .powerShell(URL(string: "https://x.ai/cli/install.ps1")!))
        XCTAssertEqual(CLITool.grok.windowsInstallCommand, "irm https://x.ai/cli/install.ps1 | iex")
        XCTAssertEqual(CLITool.grok.windowsInstallArguments(),
                       ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command",
                        "irm https://x.ai/cli/install.ps1 | iex"])
        XCTAssertEqual(CLITool.grok.windowsInstallEnvironment, [:])
    }

    func testTheInstallerEnvironmentKeepsOnlyAllowedNamesInAnyCase() {
        let environment = ["SystemRoot": #"C:\Windows"#, "Path": #"C:\Windows\System32"#, "temp": #"C:\t"#,
                           "ProgramFiles(x86)": #"C:\PF86"#, "PSModulePath": "m", "CODEX_HOME": #"C:\c"#,
                           "claude_config_dir": #"C:\k"#, "GROK_HOME": #"C:\g"#, "Grok_Bin_Dir": #"C:\b"#,
                           "codex_non_interactive": "0", "ANTHROPIC_API_KEY": "x", "OPENAI_API_KEY": "x", "XAI_API_KEY": "x",
                           "GITHUB_TOKEN": "x", "FOO_SECRET": "x", "HTTPS_PROXY": "x", "http_proxy": "x", "NO_PROXY": "x"]
        let common: Set<String> = ["SystemRoot", "Path", "temp", "ProgramFiles(x86)", "PSModulePath"]
        XCTAssertEqual(Set(CLITool.claude.windowsInstallEnvironment(from: environment).keys), common.union(["claude_config_dir"]))
        XCTAssertEqual(Set(CLITool.grok.windowsInstallEnvironment(from: environment).keys), common.union(["GROK_HOME", "Grok_Bin_Dir"]))
        XCTAssertEqual(Set(CLITool.gemini.windowsInstallEnvironment(from: environment).keys), common)
        let codex = CLITool.codex.windowsInstallEnvironment(from: environment)
        XCTAssertEqual(Set(codex.keys), common.union(["CODEX_HOME", "CODEX_NON_INTERACTIVE"]))
        XCTAssertEqual(codex["CODEX_NON_INTERACTIVE"], "1")
    }

    func testTheToolInstallersNeverGetTheUserDomainOrComputerName() {
        XCTAssertEqual(CLITool.windowsInstallAllowList, WindowsEnvironment.installerNames)
        let environment = ["USERNAME": "ava", "USERDOMAIN": "corp", "COMPUTERNAME": "pc7", "SystemRoot": #"C:\Windows"#]
        for tool in CLITool.allCases {
            let names = Set(tool.windowsInstallEnvironment(from: environment).keys.map { $0.uppercased() })
            XCTAssertTrue(names.isDisjoint(with: ["USERNAME", "USERDOMAIN", "COMPUTERNAME"]))
            XCTAssertTrue(names.contains("SYSTEMROOT"))
        }
        XCTAssertEqual(CLITool.windowsInstallAllowList.count, 27)
    }

    func testOfficialInstallersRunInWindowsPowerShell() {
        XCTAssertEqual(CLITool.claude.windowsInstallCommand, "irm https://claude.ai/install.ps1 | iex")
        XCTAssertEqual(CLITool.codex.windowsInstallCommand, "irm https://chatgpt.com/codex/install.ps1 | iex")
        XCTAssertEqual(CLITool.claude.windowsInstallArguments(),
                       ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command",
                        "irm https://claude.ai/install.ps1 | iex"])
        XCTAssertEqual(CLITool.codex.windowsInstallEnvironment, ["CODEX_NON_INTERACTIVE": "1"])
        XCTAssertEqual(CLITool.claude.windowsInstallEnvironment, [:])
        XCTAssertEqual(CLITool.windowsPowerShell(environment: environment).path,
                       URL(fileURLWithPath: #"D:\Win\System32\WindowsPowerShell\v1.0\powershell.exe"#).path)
        XCTAssertEqual(CLITool.windowsWhere(environment: [:]).path, URL(fileURLWithPath: #"C:\Windows\System32\where.exe"#).path)
        for tool in CLITool.allCases {
            XCTAssertEqual(tool.windowsInstallPage.scheme, "https")
        }
    }

    func testExecutablesAreExeOrCmdFilesOnly() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CLIToolWindowsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("folder.exe"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["a.exe", "b.CMD", "c.ps1", "d", "e.bat"] {
            try Data().write(to: directory.appendingPathComponent(name))
        }
        let accepted = ["a.exe", "b.CMD", "c.ps1", "d", "e.bat", "folder.exe", "missing.exe"]
            .filter { CLITool.isWindowsExecutable(directory.appendingPathComponent($0).path) }
        XCTAssertEqual(accepted, ["a.exe", "b.CMD"])
    }

    func testProcessRunnerRunsACmdFileInAnAwkwardFolder() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CLIToolWindowsTests-\(UUID().uuidString)/o'neil’s $x `y; & (z) %gas_unset% Zoë", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let tool = directory.appendingPathComponent("claude.cmd")
        try "@echo %*\r\n@exit /b 7\r\n".write(to: tool, atomically: true, encoding: .utf8)
        let result = await ProcessRunner.run(executable: tool, arguments: ["auth", "status"], timeout: 20, captureOutput: true)
        XCTAssertEqual(result.exitCode, 7)
        XCTAssertEqual(result.output.trimmingCharacters(in: .whitespacesAndNewlines), "auth status")
    }
}
#endif
