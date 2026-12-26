import XCTest
@testable import UsageCore

final class SetupStateTests: XCTestCase {
    private let deadline = Date(timeIntervalSince1970: 1_000)

    func testEveryProviderRowState() {
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true, fetchStatus: .ok), .ready)
        XCTAssertEqual(SetupState.resolve(installed: false, loggedIn: nil, enabled: true, fetchStatus: nil), .cliMissing)
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: false, enabled: true, fetchStatus: .needsSignIn), .notLoggedIn)
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true,
                                          fetchStatus: .rateLimited(until: deadline, wait: 60)), .rateLimited(deadline))
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true,
                                          fetchStatus: .error(message: "offline")), .readError("offline"))
        XCTAssertEqual(SetupState.resolve(installed: false, loggedIn: false, enabled: false, fetchStatus: nil), .turnedOff)
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true,
                                          fetchStatus: .ok, step: .installing), .installing)
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true,
                                          fetchStatus: .ok, step: .waitingForSignIn), .waitingForSignIn)
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true,
                                          fetchStatus: .ok, step: .readingUsage), .readingUsage)
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true,
                                          fetchStatus: .ok, failure: .installFailed("network")), .installFailed("network"))
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true,
                                          fetchStatus: .ok, failure: .binaryNotFound), .binaryNotFound)
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true,
                                          fetchStatus: .ok, failure: .loginTimedOut), .loginTimedOut)
        XCTAssertEqual(SetupState.resolve(installed: true, loggedIn: true, enabled: true,
                                          fetchStatus: .ok, failure: .loginCheckFailed), .loginCheckFailed)
    }

    func testClaudeLoginJSONParser() {
        XCTAssertEqual(CLITool.claude.parseLoginStatus(output: #"{"loggedIn":true,"authMethod":"claudeai"}"#, exitCode: 0), .loggedIn)
        XCTAssertEqual(CLITool.claude.parseLoginStatus(output: #"{"loggedIn":false}"#, exitCode: 0), .loggedOut)
        XCTAssertEqual(CLITool.claude.parseLoginStatus(output: "bad", exitCode: 0), .unknown)
        XCTAssertEqual(CLITool.claude.parseLoginStatus(output: #"{"loggedIn":true}"#, exitCode: 1), .unknown)
    }

    func testClaudeLoggedOutWithAFailingExitCodeIsLoggedOut() {
        XCTAssertEqual(CLITool.claude.parseLoginStatus(output: #"{"loggedIn":false,"authMethod":"none"}"#, exitCode: 1), .loggedOut)
        XCTAssertEqual(CLITool.claude.parseLoginStatus(output: #"{"loggedIn":false}"#, exitCode: nil), .unknown)
        XCTAssertEqual(CLITool.claude.parseLoginStatus(output: "", exitCode: 1), .unknown)
    }

    func testCodexExitCodeParser() {
        XCTAssertEqual(CLITool.codex.parseLoginStatus(output: "anything", exitCode: 0), .loggedIn)
        XCTAssertEqual(CLITool.codex.parseLoginStatus(output: "", exitCode: 1), .loggedOut)
        XCTAssertEqual(CLITool.codex.parseLoginStatus(output: "", exitCode: nil), .unknown)
    }

    func testGrokToolIsTheGrokCLIForXAI() {
        XCTAssertEqual(CLITool.grok.provider, .xai)
        XCTAssertEqual(CLITool.grok.displayName, "Grok CLI")
        XCTAssertEqual(CLITool.grok.installerURL.absoluteString, "https://x.ai/cli/install.sh")
        XCTAssertEqual(CLITool.grok.installerShell, "/bin/bash")
        XCTAssertEqual(CLITool.grok.loginArguments, ["login"])
    }

    func testGeminiToolInstallsAntigravityCLIWithGooglesInstaller() {
        XCTAssertEqual(CLITool.gemini.provider, .gemini)
        XCTAssertEqual(CLITool.gemini.displayName, "Antigravity CLI")
        XCTAssertEqual(CLITool.gemini.installerURL.absoluteString, "https://antigravity.google/cli/install.sh")
        XCTAssertEqual(CLITool.gemini.installerShell, "/bin/bash")
        XCTAssertEqual(CLITool.gemini.loginArguments, [])
        XCTAssertEqual(CLITool.gemini.loginArguments(for: "/opt/homebrew/bin/agy"), ["login"])
        XCTAssertEqual(CLITool.gemini.loginArguments(for: "/opt/homebrew/bin/gemini"), [])
    }

    func testTheNameFollowsTheExecutableThatWasFound() {
        XCTAssertEqual(CLITool.gemini.displayName(for: "/Users/me/.local/bin/agy"), "Antigravity CLI")
        XCTAssertEqual(CLITool.gemini.displayName(for: "/opt/homebrew/bin/gemini"), "Gemini CLI")
        XCTAssertEqual(CLITool.gemini.displayName(for: #"C:\Users\me\AppData\Roaming\npm\gemini.cmd"#), "Gemini CLI")
        XCTAssertEqual(CLITool.grok.displayName(for: "/Users/me/.grok/bin/grok"), "Grok CLI")
    }

    func testEveryInstallerIsAFixedVendorURL() {
        XCTAssertEqual(CLITool.allCases.map(\.installerURL.absoluteString),
                       ["https://claude.ai/install.sh", "https://chatgpt.com/codex/install.sh",
                        "https://x.ai/cli/install.sh", "https://antigravity.google/cli/install.sh"])
    }

    func testAgyOnWindowsAlsoSignsInWithLogin() {
        XCTAssertEqual(CLITool.gemini.loginArguments(for: #"C:\Users\Jo Ann\bin\agy.exe"#), ["login"])
        XCTAssertEqual(CLITool.gemini.loginArguments(for: #"C:\Tools\AGY.CMD"#), ["login"])
        XCTAssertEqual(CLITool.gemini.loginArguments(for: #"C:\Users\Jo Ann\AppData\Roaming\npm\gemini.cmd"#), [])
        XCTAssertEqual(CLITool.gemini.loginArguments(for: #"C:\agy\gemini.cmd"#), [])
        XCTAssertEqual(CLITool.gemini.loginArguments(for: #"C:\Tools\agy.ps1"#), [])
        XCTAssertEqual(CLITool.codex.loginArguments(for: #"C:\Tools\codex.exe"#), ["login"])
    }

    func testGrokAndGeminiCheckLoginWithoutRunningTheCLI() {
        XCTAssertEqual(CLITool.claude.loginCheck, .command(["auth", "status"]))
        XCTAssertEqual(CLITool.codex.loginCheck, .command(["login", "status"]))
        XCTAssertEqual(CLITool.grok.loginCheck, .grokSignIn)
        XCTAssertEqual(CLITool.gemini.loginCheck, .geminiSignIn)
    }

    func testOnlyAbsoluteWindowsPathsCount() {
        for path in [#"C:\x"#, "c:/x", #"\\server\share\x"#] {
            XCTAssertTrue(CLITool.isAbsoluteWindowsPath(path), path)
        }
        for path in ["", "C:", "C:x", "relative\\x", "/usr/bin/agy", "1:\\x", "é:\\x"] {
            XCTAssertFalse(CLITool.isAbsoluteWindowsPath(path), path)
        }
    }

    func testGrokLocatesItsOwnBinary() async {
        let expected = "/tmp/home/.grok/bin/grok"
        let found = await CLITool.grok.locate(home: "/tmp/home", isExecutable: { $0 == expected }, shellLookup: { _ in
            XCTFail("Known path should avoid shell lookup")
            return ProcessOutput(exitCode: nil, output: "")
        })
        XCTAssertEqual(found?.path, expected)
    }

    func testGeminiLocatesItsOwnBinary() async {
        let expected = "/opt/homebrew/bin/gemini"
        let found = await CLITool.gemini.locate(home: "/tmp/home", isExecutable: { $0 == expected }, shellLookup: { _ in
            XCTFail("Known path should avoid shell lookup")
            return ProcessOutput(exitCode: nil, output: "")
        })
        XCTAssertEqual(found?.path, expected)
    }

    func testAgyIsFoundWhereGooglesInstallerPutsIt() async {
        let expected = "/tmp/home/.local/bin/agy"
        let found = await CLITool.gemini.locate(home: "/tmp/home",
                                                isExecutable: { $0 == expected || $0 == "/opt/homebrew/bin/gemini" }, shellLookup: { _ in
            XCTFail("Known path should avoid shell lookup")
            return ProcessOutput(exitCode: nil, output: "")
        })
        XCTAssertEqual(found?.path, expected)
    }

    func testGeminiPrefersAgyOverGeminiWhenBothExist() async {
        let agy = "/opt/homebrew/bin/agy"
        let gemini = "/opt/homebrew/bin/gemini"
        let found = await CLITool.gemini.locate(home: "/tmp/home",
                                                isExecutable: { $0 == agy || $0 == gemini },
                                                shellLookup: { _ in
            XCTFail("Known path should avoid shell lookup")
            return ProcessOutput(exitCode: nil, output: "")
        })
        XCTAssertEqual(found?.path, agy)
    }

    func testGeminiShellLookupTriesAgyBeforeGemini() async {
        var queried: [String] = []
        let found = await CLITool.gemini.locate(home: "/tmp/home",
                                                isExecutable: { $0 == "/custom/bin/gemini" },
                                                shellLookup: { name in
            queried.append(name)
            return name == "gemini" ? ProcessOutput(exitCode: 0, output: "/custom/bin/gemini\n") : ProcessOutput(exitCode: 1, output: "")
        })
        XCTAssertEqual(queried, ["agy", "gemini"])
        XCTAssertEqual(found?.path, "/custom/bin/gemini")
    }

    func testGrokLoginStatusComesFromTheSignInEntryAndItsExpiry() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func status(_ result: Result<GrokAuth, Error>) -> LoginStatus {
            CLITool.grokLoginStatus(reader: StubGrokAuthReader(result: result), now: now)
        }
        func auth(expiresIn seconds: TimeInterval) -> GrokAuth {
            GrokAuth(accessToken: "fake-token", expiresAt: now.addingTimeInterval(seconds), accountFingerprint: "fp")
        }
        XCTAssertEqual(status(.success(auth(expiresIn: 3600))), .loggedIn)
        XCTAssertEqual(status(.success(auth(expiresIn: 0))), .loggedOut)
        XCTAssertEqual(status(.success(auth(expiresIn: -60))), .loggedOut)
        XCTAssertEqual(status(.failure(GrokAuthError.notFound)), .loggedOut)
        XCTAssertEqual(status(.failure(GrokAuthError.unreadable)), .unknown)
        XCTAssertEqual(status(.failure(GrokAuthError.malformed)), .unknown)
        XCTAssertEqual(status(.failure(GrokAuthError.ambiguous)), .unknown)
    }

    func testGeminiLoginStatusComesFromTheSignInEntryAndItsExpiry() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func status(_ result: Result<GeminiAuth, Error>) -> LoginStatus {
            CLITool.geminiLoginStatus(reader: StubGeminiAuthReader(result: result), now: now)
        }
        func auth(expiresIn seconds: TimeInterval?) -> GeminiAuth {
            GeminiAuth(accessToken: "fake-token",
                       expiresAt: seconds.map { now.addingTimeInterval($0) },
                       accountFingerprint: "fp")
        }
        XCTAssertEqual(status(.success(auth(expiresIn: 3600))), .loggedIn)
        XCTAssertEqual(status(.success(auth(expiresIn: nil))), .loggedIn)
        XCTAssertEqual(status(.success(auth(expiresIn: 0))), .loggedOut)
        XCTAssertEqual(status(.success(auth(expiresIn: -60))), .loggedOut)
        XCTAssertEqual(status(.failure(GeminiAuthError.notFound)), .loggedOut)
        XCTAssertEqual(status(.failure(GeminiAuthError.accessDenied)), .unknown)
        XCTAssertEqual(status(.failure(GeminiAuthError.unreadable)), .unknown)
        XCTAssertEqual(status(.failure(GeminiAuthError.malformed)), .unknown)
        XCTAssertEqual(status(.failure(GeminiAuthError.unsupportedAuthType)), .unknown)
    }

    func testLocateUsesKnownPathsBeforeShellAndFallsBackToLoginShell() async {
        let expected = "/tmp/home/.local/bin/claude"
        let known = await CLITool.claude.locate(home: "/tmp/home", isExecutable: { $0 == expected }, shellLookup: { _ in
            XCTFail("Known path should avoid shell lookup")
            return ProcessOutput(exitCode: nil, output: "")
        })
        XCTAssertEqual(known?.path, expected)

        let fallback = await CLITool.codex.locate(home: "/tmp/home", isExecutable: { $0 == "/opt/test/codex" },
                                                   shellLookup: { name in
            XCTAssertEqual(name, "codex")
            return ProcessOutput(exitCode: 0, output: "/opt/test/codex\n")
        })
        XCTAssertEqual(fallback?.path, "/opt/test/codex")
        let bad = await CLITool.codex.locate(home: "/tmp/home", isExecutable: { _ in false },
                                              shellLookup: { _ in ProcessOutput(exitCode: 0, output: "not a path") })
        XCTAssertNil(bad)
    }

    func testAProblemThatASignInFixesIsNotAPlainReadError() {
        func resolve(_ status: FetchStatus) -> SetupState {
            .resolve(installed: true, loggedIn: true, enabled: true, fetchStatus: status)
        }
        XCTAssertEqual(resolve(.stale(reason: "Expired", fix: .signIn)), .signInNeeded("Expired"))
        XCTAssertEqual(resolve(.stale(reason: "Offline")), .readError("Offline"))
        XCTAssertEqual(resolve(.needsSignIn), .signInNeeded(SetupState.rejectedSignIn))
    }

    func testOnlyStatesTheUserCanFixNeedAction() {
        let fixable: [SetupState] = [.cliMissing, .notLoggedIn, .loginTimedOut, .installFailed("x"),
                                     .binaryNotFound, .loginCheckFailed, .signInNeeded("x")]
        let notFixable: [SetupState] = [.ready, .rateLimited(Date()), .readError("x"), .turnedOff,
                                        .installing, .waitingForSignIn, .readingUsage, .cancelled]
        for state in fixable { XCTAssertTrue(state.needsUserAction, "\(state)") }
        for state in notFixable { XCTAssertFalse(state.needsUserAction, "\(state)") }
    }
}
