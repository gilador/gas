#if !os(Windows)
import XCTest
@testable import UsageCore

final class ProcessLineChannelTests: XCTestCase {
    private func channel(_ script: String, environment: [String: String] = [:]) -> ProcessLineChannel {
        ProcessLineChannel(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], environment: environment)
    }

    private func soon(_ seconds: TimeInterval = 5) -> Date { Date().addingTimeInterval(seconds) }

    private func childID(_ channel: ProcessLineChannel) async throws -> pid_t {
        let line = await channel.nextLine(before: soon())
        return try XCTUnwrap(line.flatMap { pid_t($0) })
    }

    private func isGone(_ pid: pid_t) -> Bool { kill(pid, 0) == -1 && errno == ESRCH }

    func testSendsAndReadsLines() async throws {
        let child = channel(#"while read -r line; do echo "got $line"; done"#)
        try await child.send("one")
        let first = await child.nextLine(before: soon())
        try await child.send("two")
        let second = await child.nextLine(before: soon())
        XCTAssertEqual(first, "got one")
        XCTAssertEqual(second, "got two")
        await child.close()
    }

    func testSplitsJoinedAndBrokenUpOutput() async {
        let child = channel(#"printf 'a\nb\nc'; sleep 0.1; printf 'd\nunfinished'"#)
        var lines: [String] = []
        while let line = await child.nextLine(before: soon()) { lines.append(line) }
        XCTAssertEqual(lines, ["a", "b", "cd"])
        await child.close()
    }

    func testChildGetsOnlyTheGivenEnvironment() async {
        let child = channel(#"echo "$GAS_TEST_VALUE|$HOME""#, environment: ["GAS_TEST_VALUE": "yes"])
        let line = await child.nextLine(before: soon())
        XCTAssertEqual(line, "yes|")
        await child.close()
    }

    func testStandardErrorIsDropped() async {
        let child = channel("echo noise >&2; echo answer")
        let line = await child.nextLine(before: soon())
        XCTAssertEqual(line, "answer")
        await child.close()
    }

    func testDeadlineGivesNilAndTheNextReadStillWorks() async throws {
        let child = channel(#"read -r line; echo "$line""#)
        let started = Date()
        let nothing = await child.nextLine(before: soon(0.2))
        let waited = Date().timeIntervalSince(started)
        XCTAssertNil(nothing)
        XCTAssertGreaterThan(waited, 0.15)
        XCTAssertLessThan(waited, 2)
        try await child.send("late")
        let line = await child.nextLine(before: soon())
        XCTAssertEqual(line, "late")
        await child.close()
    }

    func testChildThatEndsGivesNilBeforeTheDeadline() async {
        let child = channel("exit 0")
        let started = Date()
        let line = await child.nextLine(before: soon(10))
        XCTAssertNil(line)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        await child.close()
    }

    func testSendToAnEndedChildThrows() async {
        let child = channel("exit 0")
        _ = await child.nextLine(before: soon())
        await child.close()
        do {
            try await child.send("hello")
            XCTFail("expected an error")
        } catch {}
    }

    func testSendToAChildWithClosedInputThrows() async {
        let child = channel("exec 0<&-; echo ready; exec sleep 5")
        let line = await child.nextLine(before: soon())
        XCTAssertEqual(line, "ready")
        do {
            try await child.send("hello")
            XCTFail("expected an error")
        } catch {}
        await child.close()
    }

    func testCloseEndsTheChild() async throws {
        let child = channel("echo $$; exec sleep 30")
        let pid = try await childID(child)
        XCTAssertFalse(isGone(pid))
        await child.close()
        XCTAssertTrue(isGone(pid))
        await child.close()
    }

    func testCloseEndsAChildThatIgnoresTerminate() async throws {
        let child = channel("trap '' TERM; echo $$; while :; do sleep 0.05; done")
        let pid = try await childID(child)
        await child.close()
        XCTAssertTrue(isGone(pid))
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("line-channel-\(UUID().uuidString)")
    }

    private func text(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }

    func testCloseLetsAChildFinishItsWork() async {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let child = channel(#"trap 'echo terminated > "$FILE"; exit' TERM; echo ready; while read -r line; do :; done; sleep 0.1; echo saved > "$FILE""#,
                            environment: ["FILE": file.path])
        _ = await child.nextLine(before: soon())
        await child.close()
        XCTAssertEqual(text(file), "saved\n")
    }

    func testAChildCanStillWriteItsOutputWhileItFinishes() async {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let child = channel(#"echo ready; while read -r line; do :; done; head -c 300000 /dev/zero && echo saved > "$FILE""#,
                            environment: ["FILE": file.path, "PATH": "/usr/bin:/bin"])
        _ = await child.nextLine(before: soon())
        await child.close()
        XCTAssertEqual(text(file), "saved\n")
    }

    func testAChildThatStaysIsTerminatedAfterTheGrace() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let child = channel(#"trap 'echo terminated > "$FILE"; exit' TERM; echo $$; while :; do sleep 0.02; done"#,
                            environment: ["FILE": file.path, "PATH": "/usr/bin:/bin"])
        let pid = try await childID(child)
        let started = Date()
        await child.close()
        let waited = Date().timeIntervalSince(started)
        XCTAssertGreaterThan(waited, 0.4)
        XCTAssertLessThan(waited, 3)
        XCTAssertTrue(isGone(pid))
        XCTAssertEqual(text(file), "terminated\n")
    }

    func testEveryCloseReturnsOnce() async throws {
        for script in ["echo ready; read -r line", "echo ready; exec sleep 30"] {
            let child = channel(script, environment: ["PATH": "/usr/bin:/bin"])
            _ = await child.nextLine(before: soon())
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<4 { group.addTask { await child.close() } }
            }
            await child.close()
            try await Task.sleep(nanoseconds: 600_000_000)
        }
    }

    func testCloseWakesAWaitingRead() async throws {
        let child = channel("echo $$; exec sleep 30")
        _ = try await childID(child)
        let deadline = soon(10)
        let waiting = Task { await child.nextLine(before: deadline) }
        try await Task.sleep(nanoseconds: 50_000_000)
        await child.close()
        let started = Date()
        let line = await waiting.value
        XCTAssertNil(line)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testAChannelThatIsDroppedEndsTheChild() async throws {
        var child: ProcessLineChannel? = channel("echo $$; exec sleep 30")
        let pid = try await childID(XCTUnwrap(child))
        child = nil
        for _ in 0..<100 where !isGone(pid) { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(isGone(pid))
    }

    func testAnEndlessLineEndsTheReading() async {
        let child = channel("echo first; trap '' PIPE; yes 2>/dev/null | tr -d '\\n'; exec sleep 30")
        let started = Date()
        let first = await child.nextLine(before: soon(20))
        let second = await child.nextLine(before: soon(20))
        XCTAssertEqual(first, "first")
        XCTAssertNil(second)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        await child.close()
    }

    func testMissingExecutableFails() async {
        let child = ProcessLineChannel(executable: URL(fileURLWithPath: "/nonexistent/tool"), arguments: [], environment: [:])
        let line = await child.nextLine(before: soon())
        XCTAssertNil(line)
        do {
            try await child.send("hello")
            XCTFail("expected an error")
        } catch {}
        await child.close()
    }

    func testAWholeConversationWithAChild() async {
        let child = channel(#"""
        while read -r line; do
          case "$line" in
            *'"id":1'*) echo 'starting'; echo '{"id":1,"result":{}}' ;;
            *'"id":2'*) echo '{"id":2,"result":{"accountId":"a","rateLimitResetCredits":{"availableCount":1,"credits":[]}}}' ;;
            *'"id":3'*) echo '{"id":3,"result":{"outcome":"reset"}}' ;;
          esac
        done
        """#)
        let outcome = await CodexResetClient(channel: child, now: { Date() }, appVersion: "1.2.3")
            .consume(idempotencyKey: UUID(), expectedAccountTag: ResetSummary.accountTag(for: "a"), timeout: 5)
        XCTAssertEqual(outcome, .reset)
    }

    func testManyChannelsLeaveNoOpenFiles() async {
        func openFiles() -> Int { (0..<1024).filter { fcntl(Int32($0), F_GETFD) != -1 }.count }
        let warmUp = channel("exit 0")
        await warmUp.close()
        let before = openFiles()
        for _ in 0..<20 {
            let child = channel("read -r line")
            await child.close()
        }
        for _ in 0..<50 where openFiles() > before + 5 { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertLessThanOrEqual(openFiles(), before + 5)
    }
}
#endif
