import Foundation

/// Decides what the one dialog card shows: a confirmation takes the card, and notices wait behind it.
public final class DialogQueue<Notice: Identifiable, Request> where Notice.ID: Comparable {
    public enum Content {
        case notices([Notice])
        case confirmation(Request, ticket: Int)
    }

    private struct Pending {
        let request: Request
        let ticket: Int
        var confirmableAt: TimeInterval
        let answer: (Bool) -> Void
    }

    /// The second click of a double-click can land on the new card, so an action button starts to answer after this.
    private static var confirmDelay: TimeInterval { 0.6 }

    /// Called after every change of `content`, before an answer runs.
    public var onChange: (() -> Void)?
    private let clock: () -> TimeInterval
    private var notices: [Notice] = []
    private var pending: Pending?
    private var lastTicket = 0

    /// `clock` counts seconds and never goes back.
    public init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
    }

    public var content: Content? {
        if let pending { return .confirmation(pending.request, ticket: pending.ticket) }
        return notices.isEmpty ? nil : .notices(notices)
    }

    public func add(_ notice: Notice) {
        notices.removeAll { $0.id == notice.id }
        notices.append(notice)
        notices.sort { $0.id < $1.id }
        if pending == nil { onChange?() }
    }

    public func dismissNotices() {
        guard pending == nil else { return }
        notices = []
        onChange?()
    }

    /// `answer` runs once: true only for `answer(_:confirmed:)` with this ticket, false when cancelled or replaced.
    public func ask(_ request: Request, answer: @escaping (Bool) -> Void) {
        let replaced = pending
        lastTicket += 1
        pending = Pending(request: request, ticket: lastTicket,
                          confirmableAt: clock() + Self.confirmDelay, answer: answer)
        onChange?()
        replaced?.answer(false)
    }

    /// Starts the delay again, for when something that covered the card goes away.
    public func rearm() {
        guard let confirmableAt = pending?.confirmableAt else { return }
        pending?.confirmableAt = max(confirmableAt, clock() + Self.confirmDelay)
    }

    /// The ticket keeps a late click on a replaced confirmation from answering the new one. Only a single click confirms.
    public func answer(_ ticket: Int, confirmed: Bool, clickCount: Int = 1) {
        guard let pending, pending.ticket == ticket else { return }
        if confirmed && (clickCount > 1 || clock() < pending.confirmableAt) { return }
        self.pending = nil
        onChange?()
        pending.answer(confirmed)
    }
}

extension DialogQueue.Content: Equatable where Notice: Equatable, Request: Equatable {}
