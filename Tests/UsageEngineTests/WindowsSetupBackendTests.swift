#if os(Windows)
import XCTest
import WinSDK
@testable import UsageCore
@testable import UsageEngine

final class WindowsSetupBackendTests: XCTestCase {
    func testCommandLineArgumentsReadBackWithTheWindowsRules() {
        XCTAssertEqual(SignInConsole.commandLineArgument("-NoProfile"), "-NoProfile")
        XCTAssertEqual(SignInConsole.commandLineArgument(#"C:\Users\Jo Ann\gas\sign-in-claude.ps1"#),
                       #""C:\Users\Jo Ann\gas\sign-in-claude.ps1""#)
        XCTAssertEqual(SignInConsole.commandLineArgument(""), #""""#)
        XCTAssertEqual(SignInConsole.commandLineArgument(#"a "b" c"#), #""a \"b\" c""#)
        XCTAssertEqual(SignInConsole.commandLineArgument(#"C:\a b\"#), #""C:\a b\\""#)
        XCTAssertEqual(SignInConsole.commandLineArgument(#"o'neil's $x & (y) %PATH%"#), #""o'neil's $x & (y) %PATH%""#)
    }

    func testWindowsPathsUseBackslashes() {
        XCTAssertEqual(SignInConsole.windowsPath(URL(fileURLWithPath: #"C:\Users\Jo Ann\x.ps1"#)), #"C:\Users\Jo Ann\x.ps1"#)
    }

    func testThePreparedScriptReplacesAnOldMarkerAndStartsWithAByteOrderMark() throws {
        let folder = temporaryDirectory().appendingPathComponent("o'neil’s $x Zoë", isDirectory: true)
            .appendingPathComponent("sign-in", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let marker = SignInConsole.marker(for: .claude, folder: folder)
        try Data().write(to: marker)
        let executable = URL(fileURLWithPath: #"C:\Users\Jo Ann\.local\bin\claude.exe"#)
        let script = try XCTUnwrap(SignInConsole.prepare(.claude, executable: executable, folder: folder))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        let data = try Data(contentsOf: script)
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF])
        let text = String(decoding: data.dropFirst(3), as: UTF8.self)
        XCTAssertTrue(text.contains(#"& 'C:\Users\Jo Ann\.local\bin\claude.exe' 'auth' 'login' '--claudeai'"#))
        XCTAssertTrue(text.contains(PowerShellSignInScript.quoted(SignInConsole.windowsPath(marker))))
        XCTAssertNotNil(SignInConsole.prepare(.claude, executable: executable, folder: folder))
    }

    func testTheSignInFolderIsForTheUserOnly() throws {
        let folder = temporaryDirectory().appendingPathComponent("sign-in", isDirectory: true)
        XCTAssertTrue(PrivateFolder.make(folder))
        XCTAssertTrue(PrivateFolder.make(folder))
        let path = Array(SignInConsole.windowsPath(folder).utf16) + [0]
        var dacl: PACL?
        var descriptor: PSECURITY_DESCRIPTOR?
        XCTAssertEqual(GetNamedSecurityInfoW(path, SE_FILE_OBJECT, DWORD(DACL_SECURITY_INFORMATION), nil, nil, &dacl, nil, &descriptor),
                       DWORD(ERROR_SUCCESS))
        defer { LocalFree(descriptor) }
        XCTAssertEqual(dacl?.pointee.AceCount, 1)
        var control: SECURITY_DESCRIPTOR_CONTROL = 0
        var revision: DWORD = 0
        XCTAssertTrue(GetSecurityDescriptorControl(descriptor, &control, &revision))
        XCTAssertNotEqual(control & SECURITY_DESCRIPTOR_CONTROL(SE_DACL_PROTECTED), 0)
    }

    func testAFileWhereTheFolderShouldBeIsRefused() throws {
        let file = temporaryDirectory().appendingPathComponent("sign-in")
        try Data().write(to: file)
        XCTAssertFalse(PrivateFolder.make(file))
        XCTAssertNil(SignInConsole.prepare(.codex, executable: URL(fileURLWithPath: #"C:\codex.exe"#), folder: file))
    }

    func testInstallResultsBecomeGasText() {
        XCTAssertEqual(InstallText.output(exitCode: 0, started: true).exitCode, 0)
        XCTAssertEqual(InstallText.output(exitCode: 3, started: true).output, InstallText.failed)
        XCTAssertEqual(InstallText.output(exitCode: nil, started: true).output, InstallText.timedOut)
        XCTAssertEqual(InstallText.output(exitCode: nil, started: false).output, InstallText.notStarted)
    }

    func testTheBackendOffersTheVerifiedInstallers() {
        let backend = WindowsSetupBackend(stateDirectory: temporaryDirectory(), environment: [:])
        XCTAssertTrue(backend.canInstall(.claude))
        XCTAssertTrue(backend.canInstall(.codex))
        XCTAssertTrue(backend.canInstall(.grok))
        XCTAssertEqual(backend.installPage(.claude), CLITool.claude.windowsInstallPageForFixtures)
        XCTAssertEqual(backend.installPage(.codex), CLITool.codex.windowsInstallPageForFixtures)
    }

    func testTheDownloadedInstallerSeesNoSecretFromTheEnvironment() async throws {
        let secrets = ["ANTHROPIC_API_KEY": "SECRET-MARKER-ANTHROPIC", "openai_api_key": "SECRET-MARKER-OPENAI",
                       "XAI_API_KEY": "SECRET-MARKER-XAI", "GITHUB_TOKEN": "SECRET-MARKER-GITHUB",
                       "FOO_SECRET": "SECRET-MARKER-FOO", "HTTPS_PROXY": "http://user:SECRET-MARKER-PROXY@proxy.invalid:8080"]
        for (name, value) in secrets { _ = SetEnvironmentVariableW(name.wide, value.wide) }
        defer { for name in secrets.keys { _ = SetEnvironmentVariableW(name.wide, nil) } }
        var environment = ProcessInfo.processInfo.environment.merging(secrets) { _, new in new }
        environment["GROK_BIN_DIR"] = #"C:\Tools\grok"#
        let recorder = EnvironmentRecorder()
        let npm = URL(fileURLWithPath: #"C:\Program Files\nodejs\npm.cmd"#)
        let backend = WindowsSetupBackend(stateDirectory: temporaryDirectory(), environment: environment,
                                          runHidden: { _, _, variables, _ in
            recorder.record(variables)
            return HiddenRunResult(started: true, exitCode: 0, output: "", timedOut: false)
        }, locateNpm: { npm })
        let shell = URL(fileURLWithPath: HiddenChild.systemDirectory() + "\\cmd.exe")
        for tool in CLITool.allCases {
            _ = await backend.install(tool)
            let variables = try XCTUnwrap(recorder.last, "\(tool)")
            let names = Set(variables.keys.map { $0.uppercased() })
            for name in secrets.keys { XCTAssertFalse(names.contains(name.uppercased()), "\(tool) \(name)") }
            XCTAssertTrue(names.isSuperset(of: ["SYSTEMROOT", "PATH", "TEMP", "USERPROFILE", "LOCALAPPDATA"]), "\(tool)")
            XCTAssertEqual(variables["CODEX_NON_INTERACTIVE"], tool == .codex ? "1" : nil, "\(tool)")
            XCTAssertEqual(variables["GROK_BIN_DIR"], tool == .grok ? #"C:\Tools\grok"# : nil, "\(tool)")
            let child = await HiddenChild.run(executable: shell, arguments: ["/d", "/c", "set"], environment: variables,
                                              timeout: 10, captureOutput: true)
            XCTAssertEqual(child.exitCode, 0)
            XCTAssertTrue(child.output.uppercased().contains("SYSTEMROOT="), "\(tool)")
            for value in secrets.values { XCTAssertFalse(child.output.contains(value), "\(tool)") }
            XCTAssertFalse(child.output.contains("SECRET-MARKER"), "\(tool)")
        }
    }

    func testGeminiInstallsWithNpmOnlyWhenNpmIsThere() async {
        let calls = RunRecorder()
        let npm = NpmBox()
        let environment = ["Path": #"C:\Windows\System32"#, "SystemRoot": #"C:\Windows"#, "GEMINI_API_KEY": "SECRET-MARKER-GEMINI"]
        let backend = WindowsSetupBackend(stateDirectory: temporaryDirectory(), environment: environment,
                                          runHidden: { executable, arguments, variables, _ in
            calls.record(executable, arguments, variables)
            return HiddenRunResult(started: true, exitCode: 0, output: "", timedOut: false)
        }, locateNpm: { npm.url })
        XCTAssertFalse(backend.canInstall(.gemini))
        XCTAssertEqual(backend.installPage(.gemini)?.absoluteString, "https://github.com/google-gemini/gemini-cli")
        let missing = await backend.install(.gemini)
        XCTAssertEqual(missing.output, InstallText.notStarted)
        XCTAssertTrue(calls.all.isEmpty)
        XCTAssertFalse(backend.canInstall(.gemini))

        npm.url = URL(fileURLWithPath: #"C:\Program Files\nodejs\npm.cmd"#)
        let installed = await backend.install(.gemini)
        XCTAssertEqual(installed.exitCode, 0)
        XCTAssertTrue(backend.canInstall(.gemini))
        let call = calls.all.first
        XCTAssertEqual(call.map { SignInConsole.windowsPath($0.executable) }, #"C:\Program Files\nodejs\npm.cmd"#)
        XCTAssertEqual(call?.arguments, ["install", "-g", "@google/gemini-cli"])
        XCTAssertEqual(call?.variables?["Path"], #"C:\Program Files\nodejs;C:\Windows\System32"#)
        XCTAssertNil(call?.variables?["GEMINI_API_KEY"])
    }

    func testGeminiLoginIsReadFromItsSignInFilesWithoutRunningGemini() async throws {
        let home = temporaryDirectory().appendingPathComponent("gemini home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let backend = WindowsSetupBackend(stateDirectory: temporaryDirectory(), environment: ["GEMINI_CLI_HOME": home.path])
        let absent = await backend.checkLogin(.gemini, executable: URL(fileURLWithPath: #"C:\nowhere\gemini.cmd"#))
        XCTAssertEqual(absent, .loggedOut)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path), [])
    }

    func testTheGeminiSignInScriptRunsAgyLoginOrGemini() throws {
        let folder = temporaryDirectory().appendingPathComponent("sign-in", isDirectory: true)
        let agy = try XCTUnwrap(SignInConsole.prepare(.gemini, executable: URL(fileURLWithPath: #"C:\Tools\agy.exe"#), folder: folder))
        XCTAssertEqual(agy.lastPathComponent, "sign-in-gemini.ps1")
        XCTAssertTrue(String(decoding: try Data(contentsOf: agy).dropFirst(3), as: UTF8.self).contains(#"& 'C:\Tools\agy.exe' 'login'"#))
        let gemini = try XCTUnwrap(SignInConsole.prepare(.gemini, executable: URL(fileURLWithPath: #"C:\npm\gemini.cmd"#),
                                                         folder: folder))
        let text = String(decoding: try Data(contentsOf: gemini).dropFirst(3), as: UTF8.self)
        XCTAssertTrue(text.contains("& 'C:\\npm\\gemini.cmd'\r\n"))
    }

    func testGrokLoginIsReadFromItsSignInFileWithoutRunningGrok() async throws {
        let home = temporaryDirectory().appendingPathComponent("grok home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let backend = WindowsSetupBackend(stateDirectory: temporaryDirectory(), environment: ["GROK_HOME": home.path])
        let missing = URL(fileURLWithPath: #"C:\nowhere\grok.exe"#)
        let absent = await backend.checkLogin(.grok, executable: missing)
        XCTAssertEqual(absent, .loggedOut)
        try Data("{".utf8).write(to: home.appendingPathComponent("auth.json"))
        let broken = await backend.checkLogin(.grok, executable: missing)
        XCTAssertEqual(broken, .unknown)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path), ["auth.json"])
    }

    func testTheGrokSignInScriptRunsGrokLogin() throws {
        let folder = temporaryDirectory().appendingPathComponent("sign-in", isDirectory: true)
        let executable = URL(fileURLWithPath: #"C:\Users\Jo Ann\.grok\bin\grok.exe"#)
        let script = try XCTUnwrap(SignInConsole.prepare(.grok, executable: executable, folder: folder))
        XCTAssertEqual(script.lastPathComponent, "sign-in-grok.ps1")
        let text = String(decoding: try Data(contentsOf: script).dropFirst(3), as: UTF8.self)
        XCTAssertTrue(text.contains(#"& 'C:\Users\Jo Ann\.grok\bin\grok.exe' 'login'"#))
        XCTAssertTrue(text.contains("sign-in-grok.done"))
    }

    /// Opens a real console window for about three seconds, so it runs only when asked for.
    func testTheSignInConsoleOpensAVisibleWindow() throws {
        guard ProcessInfo.processInfo.environment["GAS_TEST_CONSOLE"] != nil else { throw XCTSkip("Set GAS_TEST_CONSOLE=1 to open a console window") }
        let folder = temporaryDirectory().appendingPathComponent("o'neil’s $x `y; & (z) %PATH% Zoë", isDirectory: true)
        XCTAssertTrue(PrivateFolder.make(folder))
        let result = folder.appendingPathComponent("result.txt")
        let script = folder.appendingPathComponent("check.ps1")
        let text = """
        $t = Add-Type -Name W -Namespace G -PassThru -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);'
        Write-Host 'gas console check: this window closes by itself.'
        Start-Sleep -Seconds 2
        [System.IO.File]::WriteAllText(\(PowerShellSignInScript.quoted(SignInConsole.windowsPath(result))), "visible=$($t::IsWindowVisible($t::GetConsoleWindow()))")
        """
        try (Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)).write(to: script)
        let powerShell = CLITool.windowsPowerShell(environment: ProcessInfo.processInfo.environment)
        XCTAssertTrue(SignInConsole.launchInNewConsole(powerShell, arguments: ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                                                                               SignInConsole.windowsPath(script)], directory: folder))
        let deadline = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: result.path), Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(try? String(contentsOf: result, encoding: .utf8), "visible=True")
    }

    func testTheRenewerFollowsTheSettingAndFindsClaudeThroughTheBackend() async throws {
        let folder = temporaryDirectory()
        let url = folder.appendingPathComponent("settings.json")
        let backend = StubSetupBackend()
        let renewer = try XCTUnwrap(EngineBootstrap.claudeRenewer(backend: backend, settingsURL: url, platform: .windows))
        XCTAssertTrue(renewer.isEnabled)
        var settings = SettingsStore(fileURL: url, providers: EnginePlatform.windows.providers)
        settings.set(SettingKey.renewClaudeToken, .bool(false))
        XCTAssertFalse(renewer.isEnabled)
        let result = await renewer.renew()
        XCTAssertEqual(result, .unavailable)
        XCTAssertEqual(backend.log, ["locate claude"])
    }
}
private final class EnvironmentRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String: String]?

    func record(_ environment: [String: String]?) { lock.lock(); stored = environment; lock.unlock() }
    var last: [String: String]? { lock.lock(); defer { lock.unlock() }; return stored }
}

private final class RunRecorder: @unchecked Sendable {
    struct Call {
        let executable: URL
        let arguments: [String]
        let variables: [String: String]?
    }

    private let lock = NSLock()
    private var stored: [Call] = []

    func record(_ executable: URL, _ arguments: [String], _ variables: [String: String]?) {
        lock.lock(); stored.append(Call(executable: executable, arguments: arguments, variables: variables)); lock.unlock()
    }

    var all: [Call] { lock.lock(); defer { lock.unlock() }; return stored }
}

private final class NpmBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: URL?

    var url: URL? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

private extension String {
    var wide: [UInt16] { Array(utf16) + [0] }
}
#endif
