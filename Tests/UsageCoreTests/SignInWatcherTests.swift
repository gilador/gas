import XCTest
@testable import UsageCore

@MainActor
final class SignInWatcherTests: XCTestCase {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_000)
        var sleeps: [TimeInterval] = []
    }

    private final class Checks {
        var queue: [LoginStatus]
        var fallback: LoginStatus
        var calls = 0
        init(_ queue: [LoginStatus], then fallback: LoginStatus = .loggedOut) {
            self.queue = queue
            self.fallback = fallback
        }
        func next() -> LoginStatus {
            calls += 1
            return queue.isEmpty ? fallback : queue.removeFirst()
        }
    }

    private func watcher(_ clock: Clock) -> SignInWatcher {
        SignInWatcher(interval: 2, timeout: 300, now: { clock.now }, sleep: { seconds in
            clock.sleeps.append(seconds)
            clock.now = clock.now.addingTimeInterval(seconds)
        })
    }

    func testSignInAfterBeingSignedOutRefreshesOnce() async {
        let clock = Clock()
        let checks = Checks([.loggedOut, .loggedOut, .loggedIn])
        var refreshes = 0
        let result = await watcher(clock).watch(.claude, isDone: { false }, check: { checks.next() }, onSignedIn: { refreshes += 1 }).value
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(refreshes, 1)
        XCTAssertEqual(clock.sleeps, [2, 2])
        XCTAssertEqual(checks.calls, 3)
    }

    func testGivesUpAfterFiveMinutes() async {
        let clock = Clock()
        let checks = Checks([], then: .loggedOut)
        var refreshes = 0
        let result = await watcher(clock).watch(.codex, isDone: { false }, check: { checks.next() }, onSignedIn: { refreshes += 1 }).value
        XCTAssertEqual(result, .timedOut)
        XCTAssertEqual(refreshes, 0)
        XCTAssertEqual(clock.sleeps.count, 150)
        XCTAssertEqual(checks.calls, 151)
    }

    func testAlreadySignedInWaitsForTheSignInToChange() async {
        let clock = Clock()
        let checks = Checks([.loggedIn], then: .loggedIn)
        var refreshes = 0
        let result = await watcher(clock).watch(.claude, isDone: { false }, check: { checks.next() }, onSignedIn: { refreshes += 1 }).value
        XCTAssertEqual(result, .timedOut)
        XCTAssertEqual(refreshes, 0)
    }

    func testSigningOutAndInAgainCounts() async {
        let clock = Clock()
        let checks = Checks([.loggedIn, .loggedIn, .loggedOut, .loggedIn])
        var refreshes = 0
        let result = await watcher(clock).watch(.claude, isDone: { false }, check: { checks.next() }, onSignedIn: { refreshes += 1 }).value
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(refreshes, 1)
        XCTAssertEqual(checks.calls, 4)
    }

    func testUnknownStatusKeepsPolling() async {
        let clock = Clock()
        let checks = Checks([.unknown, .unknown, .loggedIn])
        var refreshes = 0
        let result = await watcher(clock).watch(.grok, isDone: { false }, check: { checks.next() }, onSignedIn: { refreshes += 1 }).value
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(refreshes, 1)
    }

    func testClickingAgainStopsTheEarlierWatcher() async {
        let clock = Clock()
        let watcher = watcher(clock)
        let firstChecks = Checks([.loggedOut], then: .loggedIn)
        var firstRefreshes = 0
        let first = watcher.watch(.claude, isDone: { false }, check: { firstChecks.next() }, onSignedIn: { firstRefreshes += 1 })
        let secondChecks = Checks([.loggedOut, .loggedIn])
        var secondRefreshes = 0
        let second = watcher.watch(.claude, isDone: { false }, check: { secondChecks.next() }, onSignedIn: { secondRefreshes += 1 })
        let firstResult = await first.value
        let secondResult = await second.value
        XCTAssertEqual(firstResult, .cancelled)
        XCTAssertEqual(firstRefreshes, 0)
        XCTAssertEqual(secondResult, .signedIn)
        XCTAssertEqual(secondRefreshes, 1)
    }

    func testEachToolHasItsOwnWatcher() async {
        let clock = Clock()
        let watcher = watcher(clock)
        var refreshed: [CLITool] = []
        let claudeChecks = Checks([.loggedOut, .loggedIn])
        let grokChecks = Checks([.loggedOut, .loggedIn])
        let claude = watcher.watch(.claude, isDone: { false }, check: { claudeChecks.next() }, onSignedIn: { refreshed.append(.claude) })
        let grok = watcher.watch(.grok, isDone: { false }, check: { grokChecks.next() }, onSignedIn: { refreshed.append(.grok) })
        let claudeResult = await claude.value
        let grokResult = await grok.value
        XCTAssertEqual(claudeResult, .signedIn)
        XCTAssertEqual(grokResult, .signedIn)
        XCTAssertEqual(Set(refreshed), [.claude, .grok])
    }

    func testFinishedScriptCountsWhenTheCLIReportsSignedIn() async {
        let clock = Clock()
        let checks = Checks([.loggedIn], then: .loggedIn)
        var done = false
        var refreshes = 0
        let task = watcher(clock).watch(.claude, isDone: { done }, check: {
            if checks.calls == 2 { done = true }
            return checks.next()
        }, onSignedIn: { refreshes += 1 })
        let result = await task.value
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(refreshes, 1)
        XCTAssertEqual(checks.calls, 3)
    }

    func testFinishedScriptCountsWhenTheCheckCannotTell() async {
        let clock = Clock()
        let checks = Checks([], then: .unknown)
        var refreshes = 0
        let result = await watcher(clock).watch(.grok, isDone: { true }, check: { checks.next() },
                                                onSignedIn: { refreshes += 1 }).value
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(refreshes, 1)
        XCTAssertEqual(checks.calls, 2)
    }

    func testFinishedScriptDoesNotCountWhileSignedOut() async {
        let clock = Clock()
        let checks = Checks([.loggedIn], then: .loggedOut)
        var refreshes = 0
        let result = await watcher(clock).watch(.codex, isDone: { true }, check: { checks.next() },
                                                onSignedIn: { refreshes += 1 }).value
        XCTAssertEqual(result, .timedOut)
        XCTAssertEqual(refreshes, 0)
    }

    func testLogsOnlyGasOwnText() async {
        let clock = Clock()
        let checks = Checks([.loggedOut, .loggedIn])
        _ = await watcher(clock).watch(.codex, isDone: { false }, check: { checks.next() }, onSignedIn: {}).value
        XCTAssertEqual(UsageLog.recentLines().last?.hasSuffix(" signin codex status=signedIn"), true)
    }
}
