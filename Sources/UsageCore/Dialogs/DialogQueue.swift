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
        let shownAt: TimeInterval
        var rearmedAt: [TimeInterval] = []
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
                          shownAt: clock(), answer: answer)
        onChange?()
        replaced?.answer(false)
    }

    /// Starts the delay again for later presses, for when something that covered the card goes away.
    public func rearm() {
        pending?.rearmedAt.append(clock())
    }

    /// The ticket keeps a late click on a replaced confirmation from answering the new one.
    /// Only a single click confirms, and only with the time of its press, on the same clock as `clock`.
    public func answer(_ ticket: Int, confirmed: Bool, pressedAt: TimeInterval? = nil, clickCount: Int = 1) {
        guard let pending, pending.ticket == ticket else { return }
        if confirmed && (clickCount > 1 || !canConfirm(pending, pressedAt: pressedAt)) { return }
        self.pending = nil
        onChange?()
        pending.answer(confirmed)
    }

    /// A press before a menu closed is fine: it hit a visible button, and may be what closed the menu.
    private func canConfirm(_ pending: Pending, pressedAt: TimeInterval?) -> Bool {
        guard let pressedAt, pressedAt <= clock(), pressedAt >= pending.shownAt + Self.confirmDelay else { return false }
        return pending.rearmedAt.allSatisfy { pressedAt < $0 || pressedAt >= $0 + Self.confirmDelay }
    }
}

extension DialogQueue.Content: Equatable where Notice: Equatable, Request: Equatable {}
