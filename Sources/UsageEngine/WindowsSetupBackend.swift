#if os(Windows)
import Foundation
import UsageCore
import WinSDK

/// Setup on Windows: the official installers and CLI checks run hidden and end with the engine;
/// the sign-in runs in a console window of its own that outlives it.
public struct WindowsSetupBackend: SetupBackend {
    public static let installTimeout: TimeInterval = 300
    public static let statusTimeout: TimeInterval = 10

    typealias HiddenRun = @Sendable (_ executable: URL, _ arguments: [String], _ environment: [String: String]?,
                                     _ timeout: TimeInterval) async -> HiddenRunResult
    typealias LocateNpm = @Sendable () async -> URL?

    private let signInFolder: URL
    private let environment: [String: String]
    private let runHidden: HiddenRun
    private let locateNpm: LocateNpm
    private let npm = FoundNpm()

    public init(stateDirectory: URL, environment: [String: String]) {
        self.init(stateDirectory: stateDirectory, environment: environment) { executable, arguments, environment, timeout in
            await HiddenChild.run(executable: executable, arguments: arguments, environment: environment, timeout: timeout)
        }
    }

    init(stateDirectory: URL, environment: [String: String], runHidden: @escaping HiddenRun,
         locateNpm: @escaping LocateNpm = { await GeminiWindowsInstall.locateNpm() }) {
        self.signInFolder = stateDirectory.appendingPathComponent("sign-in", isDirectory: true)
        self.environment = environment
        self.runHidden = runHidden
        self.locateNpm = locateNpm
    }

    /// A missing Gemini CLI also looks for npm, so the row can say whether Set up can install it.
    public func locate(_ tool: CLITool) async -> URL? {
        let found = await tool.locateOnWindows()
        if found == nil, tool.windowsInstaller == .npm { npm.set(await locateNpm()) }
        return found
    }

    public func canInstall(_ tool: CLITool) -> Bool {
        switch tool.windowsInstaller {
        case .powerShell: return true
        case .npm: return npm.found
        case .page: return false
        }
    }

    public func installPage(_ tool: CLITool) -> URL? {
        tool.windowsInstallPage
    }

    public func install(_ tool: CLITool) async -> ProcessOutput {
        if tool.windowsInstaller == .npm { return await installWithNpm() }
        guard let arguments = tool.windowsInstallArguments() else { return InstallText.output(exitCode: nil, started: false) }
        let variables = tool.windowsInstallEnvironment(from: environment)
        let result = await runHidden(CLITool.windowsPowerShell(environment: environment), arguments, variables,
                                     Self.installTimeout)
        return InstallText.output(exitCode: result.exitCode, started: result.started)
    }

    private func installWithNpm() async -> ProcessOutput {
        let found = await locateNpm()
        npm.set(found)
        guard let found else { return InstallText.output(exitCode: nil, started: false) }
        let variables = GeminiWindowsInstall.environment(npm: SignInConsole.windowsPath(found), from: environment)
        let result = await runHidden(found, GeminiWindowsInstall.arguments, variables, Self.installTimeout)
        return InstallText.output(exitCode: result.exitCode, started: result.started)
    }

    public func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupLoginProcess)? {
        if tool == .gemini {
            // Gemini CLI signs in inside its interactive session, so it needs a visible console, as on the Mac.
            return await openSignIn(tool, executable: executable).map { _ in ConsoleLogin() }
        }
        return HiddenChild.start(executable: executable, arguments: tool.loginArguments, environment: nil, captureOutput: false)
            .map(RunningLogin.init)
    }

    public func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus {
        let arguments: [String]
        switch tool.loginCheck {
        case .grokSignIn:
            let reader = FileGrokAuthReader(fileURL: FileGrokAuthReader.defaultURL(environment: environment))
            return await Task.detached { CLITool.grokLoginStatus(reader: reader) }.value
        case .geminiSignIn:
            let reader = FileGeminiAuthReader(fileURL: FileGeminiAuthReader.defaultURL(environment: environment),
                                              antigravityFileURL: FileGeminiAuthReader.defaultAntigravityURL(environment: environment),
                                              keychainRunner: nil)
            return await Task.detached { CLITool.geminiLoginStatus(reader: reader) }.value
        case .command(let command):
            arguments = command
        }
        let result = await HiddenChild.run(executable: executable, arguments: arguments,
                                           timeout: Self.statusTimeout, captureOutput: true)
        return tool.parseLoginStatus(output: result.output, exitCode: result.exitCode)
    }

    public func openSignIn(_ tool: CLITool, executable: URL) async -> URL? {
        SignInConsole.open(tool, executable: executable, folder: signInFolder,
                           powerShell: CLITool.windowsPowerShell(environment: environment))
    }

    public static let renewRunner: ClaudeCodeRenewer.Runner = { executable, arguments in
        await HiddenChild.run(executable: executable, arguments: arguments, timeout: 90).exitCode
    }
}

/// Whether npm was there at the last look; `canInstall` is synchronous, so it reads this.
private final class FoundNpm: @unchecked Sendable {
    private let lock = NSLock()
    private var url: URL?

    var found: Bool { lock.lock(); defer { lock.unlock() }; return url != nil }

    func set(_ value: URL?) { lock.lock(); url = value; lock.unlock() }
}

/// The sign-in console outlives the engine, so there is nothing to end.
private struct ConsoleLogin: SetupLoginProcess {
    func terminate() {}
}

private final class RunningLogin: SetupLoginProcess, @unchecked Sendable {
    private let child: HiddenChild

    init(_ child: HiddenChild) { self.child = child }

    func terminate() {
        child.endTree()
    }
}

/// Writes the sign-in script into a folder only the user can open, and runs it in a new console window.
enum SignInConsole {
    static func marker(for tool: CLITool, folder: URL) -> URL {
        folder.appendingPathComponent("sign-in-\(tool.rawValue).done")
    }

    static func open(_ tool: CLITool, executable: URL, folder: URL, powerShell: URL) -> URL? {
        guard let script = prepare(tool, executable: executable, folder: folder) else { return nil }
        let arguments = ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", windowsPath(script)]
        guard launchInNewConsole(powerShell, arguments: arguments, directory: folder) else { return nil }
        return marker(for: tool, folder: folder)
    }

    /// The script file, or nil when the folder is not safe or an old marker cannot be removed.
    static func prepare(_ tool: CLITool, executable: URL, folder: URL) -> URL? {
        guard PrivateFolder.make(folder) else { return nil }
        let files = FileManager.default
        let marker = marker(for: tool, folder: folder)
        try? files.removeItem(at: marker)
        guard !files.fileExists(atPath: marker.path) else { return nil }
        let script = folder.appendingPathComponent("sign-in-\(tool.rawValue).ps1")
        try? files.removeItem(at: script)
        let data = PowerShellSignInScript.data(for: tool, executable: windowsPath(executable), marker: windowsPath(marker))
        guard (try? data.write(to: script, options: .withoutOverwriting)) != nil else { return nil }
        return script
    }

    static func windowsPath(_ url: URL) -> String {
        var path = url.path.replacingOccurrences(of: "/", with: "\\")
        if path.hasPrefix("\\"), path.dropFirst().dropFirst().hasPrefix(":") { path.removeFirst() }
        return path
    }

    /// `start` in cmd.exe would read `%` and `^` in the path, so the console is created directly.
    static func launchInNewConsole(_ executable: URL, arguments: [String], directory: URL) -> Bool {
        var commandLine = Array(([windowsPath(executable)] + arguments).map(commandLineArgument).joined(separator: " ").utf16) + [0]
        let application = Array(windowsPath(executable).utf16) + [0]
        let folder = Array(windowsPath(directory).utf16) + [0]
        var startup = STARTUPINFOW()
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var info = PROCESS_INFORMATION()
        let created = CreateProcessW(application, &commandLine, nil, nil, false,
                                     DWORD(CREATE_NEW_CONSOLE) | DWORD(CREATE_UNICODE_ENVIRONMENT),
                                     nil, folder, &startup, &info)
        guard created else { return false }
        CloseHandle(info.hThread)
        CloseHandle(info.hProcess)
        return true
    }

    /// The quoting that `CommandLineToArgvW` reads back.
    static func commandLineArgument(_ argument: String) -> String {
        guard argument.isEmpty || argument.contains(where: { " \t\n\u{0B}\"".contains($0) }) else { return argument }
        var result = "\""
        var backslashes = 0
        for character in argument {
            if character == "\\" {
                backslashes += 1
                continue
            }
            if character == "\"" {
                result += String(repeating: "\\", count: backslashes * 2 + 1) + "\""
            } else {
                result += String(repeating: "\\", count: backslashes) + String(character)
            }
            backslashes = 0
        }
        return result + String(repeating: "\\", count: backslashes * 2) + "\""
    }
}

/// A folder whose access list lets only the current user in, and that is not a link to somewhere else.
enum PrivateFolder {
    private static let alreadyExists: DWORD = 183
    private static let directoryAttribute: DWORD = 0x10
    private static let reparsePointAttribute: DWORD = 0x400
    private static let invalidAttributes: DWORD = 0xFFFF_FFFF
    private static let daclInformation: DWORD = 0x4
    private static let protectedDacl: DWORD = 0x8000_0000

    static func make(_ folder: URL) -> Bool {
        try? FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let sddl = currentUserSID().map({ "D:P(A;OICI;FA;;;\($0))" }) else { return false }
        var descriptor: PSECURITY_DESCRIPTOR?
        guard sddl.withCString(encodedAs: UTF16.self, {
            ConvertStringSecurityDescriptorToSecurityDescriptorW($0, DWORD(SDDL_REVISION_1), &descriptor, nil)
        }), let descriptor else { return false }
        defer { LocalFree(descriptor) }
        let path = Array(SignInConsole.windowsPath(folder).utf16) + [0]
        var attributes = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size),
                                             lpSecurityDescriptor: descriptor, bInheritHandle: false)
        if CreateDirectoryW(path, &attributes) { return true }
        guard GetLastError() == alreadyExists else { return false }
        let found = GetFileAttributesW(path)
        guard found != invalidAttributes, found & directoryAttribute != 0, found & reparsePointAttribute == 0 else { return false }
        return SetFileSecurityW(path, daclInformation | protectedDacl, descriptor)
    }

    static func currentUserSID() -> String? {
        var token: HANDLE?
        guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { return nil }
        defer { CloseHandle(token) }
        var size: DWORD = 0
        _ = GetTokenInformation(token, TokenUser, nil, 0, &size)
        guard size > 0 else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<TOKEN_USER>.alignment)
        defer { buffer.deallocate() }
        guard GetTokenInformation(token, TokenUser, buffer, size, &size) else { return nil }
        let user = buffer.assumingMemoryBound(to: TOKEN_USER.self).pointee
        var text: LPWSTR?
        guard ConvertSidToStringSidW(user.User.Sid, &text), let text else { return nil }
        defer { LocalFree(text) }
        return String(decodingCString: text, as: UTF16.self)
    }
}
#endif
