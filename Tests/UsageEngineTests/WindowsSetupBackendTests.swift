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
#endif
