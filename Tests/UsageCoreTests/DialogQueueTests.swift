import XCTest
@testable import UsageCore

final class DialogQueueTests: XCTestCase {
    private struct Notice: Identifiable, Equatable {
        let id: Int
        var text = ""
    }

    private typealias Queue = DialogQueue<Notice, String>

    private var answers: [String] = []

    private func ask(_ queue: Queue, _ request: String) {
        queue.ask(request) { [unowned self] in answers.append("\(request) \($0)") }
    }

    private func ticket(_ queue: Queue) -> Int? {
        guard case .confirmation(_, let ticket) = queue.content else { return nil }
        return ticket
    }

    func testNoticesShareTheCardInOrderAndTheLatestOfAKindWins() {
        let queue = Queue()
        XCTAssertNil(queue.content)
        queue.add(Notice(id: 2, text: "old"))
        queue.add(Notice(id: 1))
        queue.add(Notice(id: 2, text: "new"))
        XCTAssertEqual(queue.content, .notices([Notice(id: 1), Notice(id: 2, text: "new")]))
        queue.dismissNotices()
        XCTAssertNil(queue.content)
    }

    func testAConfirmationTakesTheCardAndNoticesComeBackAfterIt() throws {
        for confirmed in [true, false] {
            let queue = Queue()
            queue.add(Notice(id: 2))
            ask(queue, "quit")
            let ticket = try XCTUnwrap(ticket(queue))
            queue.add(Notice(id: 1))
            XCTAssertEqual(queue.content, .confirmation("quit", ticket: ticket))
            queue.answer(ticket, confirmed: confirmed)
            XCTAssertEqual(queue.content, .notices([Notice(id: 1), Notice(id: 2)]))
        }
        XCTAssertEqual(answers, ["quit true", "quit false"])
    }

    func testDismissingNoticesDoesNothingWhileAConfirmationIsOpen() throws {
        let queue = Queue()
        queue.add(Notice(id: 1))
        ask(queue, "quit")
        queue.dismissNotices()
        XCTAssertEqual(answers, [])
        queue.answer(try XCTUnwrap(ticket(queue)), confirmed: false)
        XCTAssertEqual(queue.content, .notices([Notice(id: 1)]))
    }

    func testASecondConfirmationCancelsTheFirstOnce() throws {
        let queue = Queue()
        ask(queue, "reset")
        let first = try XCTUnwrap(ticket(queue))
        ask(queue, "quit")
        XCTAssertEqual(answers, ["reset false"])
        let second = try XCTUnwrap(ticket(queue))
        XCTAssertEqual(queue.content, .confirmation("quit", ticket: second))

        queue.answer(first, confirmed: true)
        XCTAssertEqual(answers, ["reset false"])
        XCTAssertEqual(queue.content, .confirmation("quit", ticket: second))

        queue.answer(second, confirmed: true)
        queue.answer(second, confirmed: true)
        XCTAssertEqual(answers, ["reset false", "quit true"])
        XCTAssertNil(queue.content)
    }

    func testAnUnansweredConfirmationIsNeverConfirmed() {
        var queue: Queue? = Queue()
        ask(queue!, "reset")
        queue = nil
        XCTAssertEqual(answers, [])
    }

    func testTheCardChangesBeforeTheAnswerRunsAndAnAnswerCanAskAgain() throws {
        let queue = Queue()
        var shown: [Queue.Content?] = []
        queue.onChange = { [unowned queue] in shown.append(queue.content) }
        queue.ask("first") { [unowned self, unowned queue] _ in
            XCTAssertEqual(shown.count, 2)
            XCTAssertNil(shown.last!)
            ask(queue, "second")
        }
        queue.answer(try XCTUnwrap(ticket(queue)), confirmed: true)
        XCTAssertEqual(queue.content, .confirmation("second", ticket: try XCTUnwrap(ticket(queue))))
        XCTAssertEqual(answers, [])
    }
}
