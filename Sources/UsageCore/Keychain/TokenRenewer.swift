import Foundation

public enum RenewResult: Sendable, Equatable {
    /// The CLI ran and answered.
    case renewed
    /// The CLI ran and refused, which means it is not logged in.
    case failed
    /// The CLI was not found, could not start, or took too long.
    case unavailable
}

public protocol TokenRenewer: Sendable {
    var isEnabled: Bool { get }
    func renew() async -> RenewResult
}

final class RenewAttemptLog: @unchecked Sendable {
    private let lock = NSLock()
    private var last: (date: Date, result: RenewResult)?

    /// Nil when a new try may start (and marks it started); otherwise the result of the try within the gap.
    func begin(at date: Date, gap: TimeInterval) -> RenewResult? {
        lock.lock(); defer { lock.unlock() }
        if let last, date.timeIntervalSince(last.date) < gap { return last.result }
        last = (date, .unavailable)
        return nil
    }

    func finish(_ result: RenewResult) {
        lock.lock(); defer { lock.unlock() }
        if let date = last?.date { last = (date, result) }
    }
}
