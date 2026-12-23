import Foundation

/// Splits a child's output into lines and hands them out, for the line channels of both systems.
public final class LineInbox: @unchecked Sendable {
    static let lineLimit = 1_000_000
    static let queueLimit = 4_000_000

    private let lock = NSLock()
    private var partial = Data()
    private var lines: [String] = []
    private var queuedBytes = 0
    private var ended = false
    private var reader: (id: UUID, continuation: CheckedContinuation<String?, Never>)?

    public init() {}

    /// False once the reading is over, also after a line or a queue longer than its limit.
    @discardableResult
    public func receive(_ data: Data) -> Bool {
        locked {
            guard !ended else { return false }
            partial.append(data)
            var rest = partial[...]
            while !ended, let newline = rest.firstIndex(of: UInt8(ascii: "\n")) {
                queue(String(decoding: rest[..<newline], as: UTF8.self))
                rest = rest[rest.index(after: newline)...]
            }
            if !ended { partial = Data(rest) }
            if partial.count > Self.lineLimit { finish() }
            if reader != nil, !lines.isEmpty { answer(takeLine()) }
            return !ended
        }
    }

    /// No more output comes; lines that already arrived can still be read.
    public func end() {
        locked { finish() }
    }

    public func close() {
        locked {
            lines = []
            queuedBytes = 0
            finish()
        }
    }

    /// The next line, or nil at the deadline or after the end.
    public func nextLine(before deadline: Date) async -> String? {
        await withCheckedContinuation { continuation in
            locked {
                let remaining = deadline.timeIntervalSinceNow
                if remaining > 0, !lines.isEmpty {
                    continuation.resume(returning: takeLine())
                    return
                }
                guard remaining > 0, !ended else {
                    continuation.resume(returning: nil)
                    return
                }
                answer(nil)
                let id = UUID()
                reader = (id, continuation)
                DispatchQueue.global(qos: .utility).asyncAfter(wallDeadline: .now() + remaining) { [weak self] in
                    self?.expire(id)
                }
            }
        }
    }

    private func expire(_ id: UUID) {
        locked { if reader?.id == id { answer(nil) } }
    }

    private func queue(_ line: String) {
        lines.append(line)
        queuedBytes += Self.size(line)
        if queuedBytes > Self.queueLimit { finish() }
    }

    private func takeLine() -> String {
        let line = lines.removeFirst()
        queuedBytes -= Self.size(line)
        return line
    }

    private static func size(_ line: String) -> Int { line.utf8.count + 1 }

    private func finish() {
        ended = true
        partial = Data()
        if lines.isEmpty { answer(nil) }
    }

    private func answer(_ line: String?) {
        reader?.continuation.resume(returning: line)
        reader = nil
    }

    private func locked<Result>(_ body: () -> Result) -> Result {
        lock.lock(); defer { lock.unlock() }
        return body()
    }
}
