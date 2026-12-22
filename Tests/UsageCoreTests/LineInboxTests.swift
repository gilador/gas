import XCTest
@testable import UsageCore

final class LineInboxTests: XCTestCase {
    private let inbox = LineInbox()

    private func soon(_ seconds: TimeInterval = 5) -> Date { Date().addingTimeInterval(seconds) }

    func testSplitsJoinedAndBrokenUpOutputAndDropsAnUnfinishedLine() async {
        for part in ["a\nb\nc", "d\n", "unfinished"] { inbox.receive(Data(part.utf8)) }
        inbox.end()
        var lines: [String] = []
        while let line = await inbox.nextLine(before: soon()) { lines.append(line) }
        XCTAssertEqual(lines, ["a", "b", "cd"])
    }

    func testAWaitingReadGetsTheNextLine() async {
        let deadline = soon()
        let waiting = Task { [inbox] in await inbox.nextLine(before: deadline) }
        try? await Task.sleep(nanoseconds: 30_000_000)
        inbox.receive(Data("late\n".utf8))
        let line = await waiting.value
        XCTAssertEqual(line, "late")
    }

    func testDeadlineGivesNilAndTheNextReadStillWorks() async {
        let started = Date()
        let nothing = await inbox.nextLine(before: soon(0.1))
        XCTAssertNil(nothing)
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.08)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        inbox.receive(Data("x\n".utf8))
        let past = await inbox.nextLine(before: soon(-1))
        XCTAssertNil(past)
        let line = await inbox.nextLine(before: soon())
        XCTAssertEqual(line, "x")
    }

    func testEndAndCloseWakeAWaitingRead() async {
        for finish in [LineInbox.end, LineInbox.close] {
            let inbox = LineInbox()
            let deadline = soon(10)
            let waiting = Task { await inbox.nextLine(before: deadline) }
            try? await Task.sleep(nanoseconds: 30_000_000)
            let started = Date()
            finish(inbox)()
            let line = await waiting.value
            XCTAssertNil(line)
            XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        }
    }

    func testCloseDropsWaitingLinesAndLaterOutput() async {
        inbox.receive(Data("a\n".utf8))
        inbox.close()
        inbox.receive(Data("b\n".utf8))
        let line = await inbox.nextLine(before: soon())
        XCTAssertNil(line)
    }

    func testALineWithoutEndStopsTheReading() async {
        XCTAssertTrue(inbox.receive(Data("a\n".utf8)))
        XCTAssertFalse(inbox.receive(Data(repeating: 65, count: LineInbox.lineLimit + 1)))
        XCTAssertFalse(inbox.receive(Data("\nb\n".utf8)))
        let first = await inbox.nextLine(before: soon())
        let second = await inbox.nextLine(before: soon())
        XCTAssertEqual(first, "a")
        XCTAssertNil(second)
    }
}
