import XCTest
@testable import UsageCore

final class DialogQueueTests: XCTestCase {
    private struct Notice: Identifiable, Equatable {
        let id: Int
        var text = ""
    }

    private typealias Queue = DialogQueue<Notice, String>

    private var answers: [String] = []
    private var time: TimeInterval = 0

    /// Every look at the clock is a second later, so nothing here is too early.
    private func slowQueue() -> Queue {
        Queue(clock: { [unowned self] in
            time += 1
            return time
        })
    }

    private func ask(_ queue: Queue, _ request: String) {
        queue.ask(request) { [unowned self] in answers.append("\(request) \($0)") }
    }

    private func ticket(_ queue: Queue) -> Int? {
        guard case .confirmation(_, let ticket) = queue.content else { return nil }
        return ticket
    }

    func testNoticesShareTheCardInOrderAndTheLatestOfAKindWins() {
        let queue = slowQueue()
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
            let queue = slowQueue()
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
        let queue = slowQueue()
        queue.add(Notice(id: 1))
        ask(queue, "quit")
        queue.dismissNotices()
        XCTAssertEqual(answers, [])
        queue.answer(try XCTUnwrap(ticket(queue)), confirmed: false)
        XCTAssertEqual(queue.content, .notices([Notice(id: 1)]))
    }

    func testASecondConfirmationCancelsTheFirstOnce() throws {
        let queue = slowQueue()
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

    func testAConfirmationIsNotConfirmedInItsFirstMoment() throws {
        let queue = Queue(clock: { [unowned self] in time })
        ask(queue, "reset")
        let first = try XCTUnwrap(ticket(queue))
        time = 0.59
        queue.answer(first, confirmed: true)
        XCTAssertEqual(answers, [])
        XCTAssertEqual(queue.content, .confirmation("reset", ticket: first))

        ask(queue, "quit")
        let second = try XCTUnwrap(ticket(queue))
        time = 1
        queue.answer(first, confirmed: true)
        queue.answer(second, confirmed: true)
        XCTAssertEqual(answers, ["reset false"])
        XCTAssertEqual(queue.content, .confirmation("quit", ticket: second))

        time = 0.59 + 0.6
        queue.answer(second, confirmed: true)
        XCTAssertEqual(answers, ["reset false", "quit true"])
        XCTAssertNil(queue.content)
    }

    func testCancelWorksAtOnce() throws {
        let queue = Queue(clock: { 0 })
        ask(queue, "reset")
        queue.answer(try XCTUnwrap(ticket(queue)), confirmed: false)
        XCTAssertEqual(answers, ["reset false"])
        XCTAssertNil(queue.content)
    }

    func testOnlyASingleClickConfirms() throws {
        let queue = slowQueue()
        ask(queue, "reset")
        let ticket = try XCTUnwrap(ticket(queue))
        for clickCount in [2, 3] {
            queue.answer(ticket, confirmed: true, clickCount: clickCount)
            XCTAssertEqual(answers, [])
            XCTAssertEqual(queue.content, .confirmation("reset", ticket: ticket))
        }
        queue.answer(ticket, confirmed: true, clickCount: 1)
        XCTAssertEqual(answers, ["reset true"])
        XCTAssertNil(queue.content)
    }

    func testAMultiClickOnCancelCancels() throws {
        let queue = slowQueue()
        ask(queue, "reset")
        queue.answer(try XCTUnwrap(ticket(queue)), confirmed: false, clickCount: 2)
        XCTAssertEqual(answers, ["reset false"])
        XCTAssertNil(queue.content)
    }

    func testRearmingStartsTheDelayAgain() throws {
        let queue = Queue(clock: { [unowned self] in time })
        ask(queue, "reset")
        let ticket = try XCTUnwrap(ticket(queue))
        time = 10
        queue.rearm()
        time = 10.59
        queue.answer(ticket, confirmed: true)
        XCTAssertEqual(answers, [])
        XCTAssertEqual(queue.content, .confirmation("reset", ticket: ticket))
        time = 10.61
        queue.answer(ticket, confirmed: true)
        XCTAssertEqual(answers, ["reset true"])
        XCTAssertNil(queue.content)
    }

    func testRearmingDuringTheFirstDelayDoesNotShortenIt() throws {
        let queue = Queue(clock: { [unowned self] in time })
        time = 1
        ask(queue, "reset")
        let ticket = try XCTUnwrap(ticket(queue))
        time = 0.5
        queue.rearm()
        time = 1.59
        queue.answer(ticket, confirmed: true)
        XCTAssertEqual(answers, [])
        time = 1.61
        queue.answer(ticket, confirmed: true)
        XCTAssertEqual(answers, ["reset true"])
    }

    func testRearmingWithoutAConfirmationChangesNothing() throws {
        let queue = Queue(clock: { [unowned self] in time })
        var changes = 0
        queue.onChange = { changes += 1 }
        queue.rearm()
        XCTAssertNil(queue.content)
        queue.add(Notice(id: 1))
        queue.rearm()
        XCTAssertEqual(queue.content, .notices([Notice(id: 1)]))
        XCTAssertEqual(changes, 1)
        queue.dismissNotices()
        XCTAssertNil(queue.content)
    }

    func testARearmedConfirmationThatIsReplacedIsCancelledOnce() throws {
        let queue = Queue(clock: { [unowned self] in time })
        ask(queue, "reset")
        let first = try XCTUnwrap(ticket(queue))
        time = 1
        queue.rearm()
        ask(queue, "quit")
        time = 2
        queue.answer(first, confirmed: true)
        XCTAssertEqual(answers, ["reset false"])
        queue.answer(try XCTUnwrap(ticket(queue)), confirmed: true)
        XCTAssertEqual(answers, ["reset false", "quit true"])
    }

    func testAnUnansweredConfirmationIsNeverConfirmed() {
        var queue: Queue? = Queue()
        ask(queue!, "reset")
        queue = nil
        XCTAssertEqual(answers, [])
    }

    func testTheCardChangesBeforeTheAnswerRunsAndAnAnswerCanAskAgain() throws {
        let queue = slowQueue()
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
