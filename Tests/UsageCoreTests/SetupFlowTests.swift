import XCTest
@testable import UsageCore

@MainActor
final class SetupFlowTests: XCTestCase {
    private final class Login: SetupRunningLogin {
        var terminated = false
        func terminate() { terminated = true }
    }

    private final class FakeRunner: SetupRunner {
        var path: URL? = URL(fileURLWithPath: "/opt/test/claude")
        var installResult = ProcessOutput(exitCode: 0, output: "")
        var checks: [LoginStatus] = [.loggedIn]
        var refreshed: FetchStatus? = .ok
        var installCalls = 0
        var loginCalls = 0
        var refreshCalls = 0
        var refreshesAfterSignIn = 0
        var sleepCalls = 0
        var onSleep: (() -> Void)?
        var onLocate: (() async -> Void)?
        var onInstall: (() async -> Void)?
        var turnedOn: [ProviderID] = []
        var callsBeforeTurnOn: Int?
        let login = Login()

        func locate(_ tool: CLITool) async -> URL? {
            await onLocate?()
            return path
        }
        func turnOn(_ provider: ProviderID) async {
            turnedOn.append(provider)
            callsBeforeTurnOn = loginCalls + refreshCalls
        }
        func install(_ tool: CLITool) async -> ProcessOutput {
            installCalls += 1
            await onInstall?()
            if installResult.exitCode == 0 { path = URL(fileURLWithPath: "/opt/test/claude") }
            return installResult
        }
        func startLogin(_ tool: CLITool, executable: URL) async -> (any SetupRunningLogin)? {
            loginCalls += 1
            return login
        }
        func checkLogin(_ tool: CLITool, executable: URL) async -> LoginStatus {
            checks.isEmpty ? .loggedOut : checks.removeFirst()
        }
        func sleepForStatusCheck() async {
            sleepCalls += 1
            onSleep?()
        }
        func refresh(_ provider: ProviderID, afterSignIn: Bool) async -> FetchStatus? {
            refreshCalls += 1
            refreshesAfterSignIn += afterSignIn ? 1 : 0
            return refreshed
        }
    }

    func testFullInstallLoginAndRefreshSuccess() async {
        let runner = FakeRunner()
        runner.path = nil
        runner.checks = [.loggedOut, .loggedOut, .loggedIn]
        let flow = SetupFlow(tool: .claude, runner: runner, pollLimit: 3)
        await flow.setUp()
        XCTAssertEqual(flow.state, .ready)
        XCTAssertEqual(runner.installCalls, 1)
        XCTAssertEqual(runner.loginCalls, 1)
        XCTAssertEqual(runner.sleepCalls, 2)
        XCTAssertEqual(runner.refreshCalls, 1)
        XCTAssertTrue(runner.login.terminated)
    }

    func testOnlyAFinishedSignInSkipsTheDebounce() async {
        let fresh = FakeRunner()
        fresh.checks = [.loggedOut, .loggedIn]
        await SetupFlow(tool: .claude, runner: fresh, pollLimit: 3).setUp()
        XCTAssertEqual([fresh.refreshCalls, fresh.refreshesAfterSignIn], [1, 1])
        let earlier = FakeRunner()
        await SetupFlow(tool: .claude, runner: earlier).setUp()
        XCTAssertEqual([earlier.refreshCalls, earlier.refreshesAfterSignIn], [1, 0])
        let again = FakeRunner()
        await SetupFlow(tool: .claude, runner: again).tryAgain()
        XCTAssertEqual([again.refreshCalls, again.refreshesAfterSignIn], [1, 0])
    }

    func testInstallFailureShowsLastOutputLineAndDoesNotSignIn() async {
        let runner = FakeRunner()
        runner.path = nil
        runner.installResult = ProcessOutput(exitCode: 1, output: "downloading\nnetwork failed\n")
        let flow = SetupFlow(tool: .claude, runner: runner)
        await flow.setUp()
        XCTAssertEqual(flow.state, .installFailed("network failed"))
        XCTAssertEqual(runner.loginCalls, 0)
        XCTAssertEqual(runner.refreshCalls, 0)
    }

    func testSignInTimeoutStopsProcess() async {
        let runner = FakeRunner()
        runner.checks = [.loggedOut, .loggedOut, .loggedOut]
        let flow = SetupFlow(tool: .claude, runner: runner, pollLimit: 2)
        await flow.setUp()
        XCTAssertEqual(flow.state, .loginTimedOut)
        XCTAssertTrue(runner.login.terminated)
        XCTAssertEqual(runner.refreshCalls, 0)
    }

    func testCancelStopsChecksAndSignInProcess() async {
        let runner = FakeRunner()
        runner.checks = [.loggedOut, .loggedOut]
        let flow = SetupFlow(tool: .claude, runner: runner, pollLimit: 150)
        runner.onSleep = { flow.cancel() }
        await flow.setUp()
        XCTAssertEqual(flow.state, .cancelled)
        XCTAssertTrue(runner.login.terminated)
        XCTAssertEqual(runner.sleepCalls, 1)
        XCTAssertEqual(runner.refreshCalls, 0)
    }

    func testTryAgainChecksLoginThenRefreshesOnce() async {
        let runner = FakeRunner()
        let flow = SetupFlow(tool: .claude, runner: runner)
        await flow.tryAgain()
        XCTAssertEqual(flow.state, .ready)
        XCTAssertEqual(runner.installCalls, 0)
        XCTAssertEqual(runner.loginCalls, 0)
        XCTAssertEqual(runner.refreshCalls, 1)
    }

    func testCachedGoodUsageDoesNotHideMissingCLI() async {
        let runner = FakeRunner()
        runner.path = nil
        let flow = SetupFlow(tool: .claude, runner: runner)
        await flow.inspect(enabled: true, fetchStatus: .ok)
        XCTAssertEqual(flow.state, .cliMissing)
    }

    func testCachedGoodUsageDoesNotHideLoggedOutCLIButToleratesUnknownStatus() async {
        let runner = FakeRunner()
        runner.checks = [.loggedOut, .unknown]
        let flow = SetupFlow(tool: .claude, runner: runner)
        await flow.inspect(enabled: true, fetchStatus: .ok)
        XCTAssertEqual(flow.state, .notLoggedIn)
        await flow.inspect(enabled: true, fetchStatus: .ok)
        XCTAssertEqual(flow.state, .ready)
    }

    func testTryAgainAfterCancelRestartsSetup() async {
        let runner = FakeRunner()
        runner.checks = [.loggedOut, .loggedOut, .loggedOut, .loggedIn]
        let flow = SetupFlow(tool: .gemini, runner: runner, pollLimit: 10)
        runner.onSleep = { flow.cancel() }
        await flow.setUp()
        XCTAssertEqual(flow.state, .cancelled)

        runner.onSleep = nil
        await flow.tryAgain()
        XCTAssertEqual(flow.state, .ready)
        XCTAssertEqual(runner.loginCalls, 2)
    }

    func testAnOffProviderSaysWhetherItsCLIIsInstalled() async {
        let runner = FakeRunner()
        let flow = SetupFlow(tool: .claude, runner: runner)
        await flow.inspect(enabled: false, fetchStatus: nil)
        XCTAssertEqual(flow.state, .turnedOff)
        XCTAssertEqual(runner.checks.count, 1)
        runner.path = nil
        await flow.inspect(enabled: false, fetchStatus: .ok)
        XCTAssertEqual(flow.state, .cliMissing)
        XCTAssertEqual(runner.turnedOn, [])
    }

    func testTurningOffEndsAsAnInspectionWould() async {
        let runner = FakeRunner()
        let flow = SetupFlow(tool: .claude, runner: runner)
        await flow.turnOff()
        XCTAssertEqual(flow.state, .turnedOff)
        runner.path = nil
        await flow.turnOff()
        XCTAssertEqual(flow.state, .cliMissing)
    }

    func testTurningOffDuringAnInstallStopsItAndDoesNotTurnTheProviderOn() async {
        let runner = FakeRunner()
        runner.path = nil
        let flow = SetupFlow(tool: .claude, runner: runner)
        runner.onInstall = { await flow.turnOff() }
        await flow.setUp()
        XCTAssertEqual(flow.state, .cliMissing)
        XCTAssertEqual(runner.turnedOn, [])
        XCTAssertEqual(runner.refreshCalls, 0)
    }

    func testANewInspectionWinsOverTurningOff() async {
        let runner = FakeRunner()
        let flow = SetupFlow(tool: .claude, runner: runner)
        runner.onLocate = {
            runner.onLocate = nil
            await flow.inspect(enabled: true, fetchStatus: .ok)
        }
        await flow.turnOff()
        XCTAssertEqual(flow.state, .ready)
    }

    func testSettingUpTurnsTheProviderOnBeforeTheSignIn() async {
        let runner = FakeRunner()
        runner.path = nil
        runner.checks = [.loggedOut, .loggedIn]
        let flow = SetupFlow(tool: .grok, runner: runner)
        await flow.setUp()
        XCTAssertEqual(flow.state, .ready)
        XCTAssertEqual(runner.turnedOn, [.xai])
        XCTAssertEqual(runner.callsBeforeTurnOn, 0)
    }

    func testSettingUpAnInstalledToolTurnsItOnToo() async {
        let runner = FakeRunner()
        await SetupFlow(tool: .codex, runner: runner).setUp()
        XCTAssertEqual(runner.installCalls, 0)
        XCTAssertEqual(runner.turnedOn, [.openai])
    }

    func testAFailedInstallDoesNotTurnTheProviderOn() async {
        let runner = FakeRunner()
        runner.path = nil
        runner.installResult = ProcessOutput(exitCode: 1, output: "network failed")
        await SetupFlow(tool: .grok, runner: runner).setUp()
        XCTAssertEqual(runner.turnedOn, [])
    }

    func testTryAgainTurnsTheProviderOnOnlyWhenTheCLIIsFound() async {
        let runner = FakeRunner()
        runner.path = nil
        let flow = SetupFlow(tool: .grok, runner: runner)
        await flow.tryAgain()
        XCTAssertEqual(flow.state, .cliMissing)
        XCTAssertEqual(runner.turnedOn, [])
        runner.path = URL(fileURLWithPath: "/opt/test/grok")
        await flow.tryAgain()
        XCTAssertEqual(flow.state, .ready)
        XCTAssertEqual(runner.turnedOn, [.xai])
        XCTAssertEqual(runner.callsBeforeTurnOn, 0)
    }
}
