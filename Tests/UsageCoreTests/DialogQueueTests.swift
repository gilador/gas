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

    /// One click, pressed and answered at the present time.
    private func confirm(_ queue: Queue, _ ticket: Int) {
        queue.answer(ticket, confirmed: true, pressedAt: time)
    }

    private func slowConfirm(_ queue: Queue, _ ticket: Int) {
        time += 1
        confirm(queue, ticket)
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
            queue.answer(ticket, confirmed: confirmed, pressedAt: time + 1)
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

        slowConfirm(queue, first)
        XCTAssertEqual(answers, ["reset false"])
        XCTAssertEqual(queue.content, .confirmation("quit", ticket: second))

        slowConfirm(queue, second)
        slowConfirm(queue, second)
        XCTAssertEqual(answers, ["reset false", "quit true"])
        XCTAssertNil(queue.content)
    }

    func testAConfirmationIsNotConfirmedInItsFirstMoment() throws {
        let queue = Queue(clock: { [unowned self] in time })
        ask(queue, "reset")
        let first = try XCTUnwrap(ticket(queue))
        time = 0.59
        confirm(queue, first)
        XCTAssertEqual(answers, [])
        XCTAssertEqual(queue.content, .confirmation("reset", ticket: first))

        ask(queue, "quit")
        let second = try XCTUnwrap(ticket(queue))
        time = 1
        confirm(queue, first)
        confirm(queue, second)
        XCTAssertEqual(answers, ["reset false"])
        XCTAssertEqual(queue.content, .confirmation("quit", ticket: second))

        time = 0.59 + 0.6
        confirm(queue, second)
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
            queue.answer(ticket, confirmed: true, pressedAt: time + 1, clickCount: clickCount)
            XCTAssertEqual(answers, [])
            XCTAssertEqual(queue.content, .confirmation("reset", ticket: ticket))
        }
        slowConfirm(queue, ticket)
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

    /// A confirmation shown at 0 and menus that closed at `closes`, answered at `answeredAt`.
    private func outcome(pressedAt: TimeInterval?, answeredAt: TimeInterval, closes: [TimeInterval] = []) throws -> [String] {
        answers = []
        time = 0
        let queue = Queue(clock: { [unowned self] in time })
        ask(queue, "reset")
        let ticket = try XCTUnwrap(ticket(queue))
        for close in closes {
            time = close
            queue.rearm()
        }
        time = answeredAt
        queue.answer(ticket, confirmed: true, pressedAt: pressedAt)
        XCTAssertEqual(queue.content, answers.isEmpty ? .confirmation("reset", ticket: ticket) : nil)
        return answers
    }

    func testAPressThatClosesTheMenuConfirms() throws {
        XCTAssertEqual(try outcome(pressedAt: 10, answeredAt: 10.1, closes: [10.01]), ["reset true"])
        XCTAssertEqual(try outcome(pressedAt: 10, answeredAt: 10.4, closes: [10.01, 10.3]), ["reset true"])
    }

    func testAPressAfterAMenuClosedWaitsForTheWholeDelay() throws {
        XCTAssertEqual(try outcome(pressedAt: 10, answeredAt: 10.1, closes: [10]), [])
        XCTAssertEqual(try outcome(pressedAt: 10.1, answeredAt: 10.2, closes: [10]), [])
        XCTAssertEqual(try outcome(pressedAt: 10.1, answeredAt: 11, closes: [10]), [])
        XCTAssertEqual(try outcome(pressedAt: 10.6, answeredAt: 10.7, closes: [10]), ["reset true"])
    }

    func testAPressThatClosesASecondMenuStillWaitsForTheFirst() throws {
        XCTAssertEqual(try outcome(pressedAt: 10.3, answeredAt: 10.5, closes: [10, 10.4]), [])
        XCTAssertEqual(try outcome(pressedAt: 10.3, answeredAt: 11.5, closes: [10, 10.4, 10.8, 11.2]), [])
        XCTAssertEqual(try outcome(pressedAt: 10.7, answeredAt: 10.9, closes: [10, 10.8]), ["reset true"])
    }

    func testAPressInTheFirstDelayIsIgnoredHoweverLateItsAnswer() throws {
        XCTAssertEqual(try outcome(pressedAt: 0.59, answeredAt: 5), [])
        XCTAssertEqual(try outcome(pressedAt: 0.3, answeredAt: 5, closes: [0.4]), [])
        XCTAssertEqual(try outcome(pressedAt: 0.6, answeredAt: 5), ["reset true"])
    }

    func testAMissingStaleOrFuturePressIsIgnoredAndTheNextClickConfirms() throws {
        let queue = Queue(clock: { [unowned self] in time })
        time = 10
        ask(queue, "reset")
        let ticket = try XCTUnwrap(ticket(queue))
        time = 20
        for pressedAt in [nil, 9, 20.1] as [TimeInterval?] {
            queue.answer(ticket, confirmed: true, pressedAt: pressedAt)
            XCTAssertEqual(answers, [])
            XCTAssertEqual(queue.content, .confirmation("reset", ticket: ticket))
        }
        confirm(queue, ticket)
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
        confirm(queue, first)
        XCTAssertEqual(answers, ["reset false"])
        confirm(queue, try XCTUnwrap(ticket(queue)))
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
        slowConfirm(queue, try XCTUnwrap(ticket(queue)))
        XCTAssertEqual(queue.content, .confirmation("second", ticket: try XCTUnwrap(ticket(queue))))
        XCTAssertEqual(answers, [])
    }
}
