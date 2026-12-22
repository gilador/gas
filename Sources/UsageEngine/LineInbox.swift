import Foundation

/// The lines of a child's output, handed out as `ProcessLineChannel` does. It touches no system API, so it is tested on every system.
final class LineInbox: @unchecked Sendable {
    static let lineLimit = 1_000_000

    private let lock = NSLock()
    private var partial = Data()
    private var lines: [String] = []
    private var ended = false
    private var reader: (id: UUID, continuation: CheckedContinuation<String?, Never>)?

    func receive(_ data: Data) {
        locked {
            guard !ended else { return }
            partial.append(data)
            while let newline = partial.firstIndex(of: UInt8(ascii: "\n")) {
                lines.append(String(decoding: partial[..<newline], as: UTF8.self))
                partial = Data(partial[partial.index(after: newline)...])
            }
            if partial.count > Self.lineLimit { finish() }
            if reader != nil, !lines.isEmpty { answer(lines.removeFirst()) }
        }
    }

    /// No more output comes; lines that already arrived can still be read.
    func end() {
        locked { finish() }
    }

    func close() {
        locked {
            lines = []
            finish()
        }
    }

    func nextLine(before deadline: Date) async -> String? {
        await withCheckedContinuation { continuation in
            locked {
                let remaining = deadline.timeIntervalSinceNow
                if remaining > 0, !lines.isEmpty {
                    continuation.resume(returning: lines.removeFirst())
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

    private func finish() {
        ended = true
        partial = Data()
        if lines.isEmpty { answer(nil) }
    }

    private func answer(_ line: String?) {
        reader?.continuation.resume(returning: line)
        reader = nil
    }

    private func locked(_ body: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        body()
    }
}
