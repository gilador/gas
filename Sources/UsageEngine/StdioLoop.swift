import Foundation
import UsageCore

public protocol LineReader: Sendable {
    /// Blocks until a line arrives; nil at end of input.
    func readLine() -> String?
}

public protocol LineWriter: Sendable {
    /// Throws when the line cannot be written, for example after the UI closed the pipe.
    func write(_ line: String) throws
}

public struct StandardInputReader: LineReader {
    public init() {}

    public func readLine() -> String? {
        Swift.readLine(strippingNewline: true)
    }
}

public final class StandardOutputWriter: LineWriter, @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle

    public init(handle: FileHandle = .standardOutput) {
        self.handle = handle
    }

    public func write(_ line: String) throws {
        lock.lock(); defer { lock.unlock() }
        try handle.write(contentsOf: Data((line + "\n").utf8))
    }
}

/// Turns messages into protocol lines; a message that cannot be encoded is dropped, never half-written.
/// After a failed write nothing more is written, and `onBroken` runs once.
public final class LineSink: MessageSink, @unchecked Sendable {
    private let writer: any LineWriter
    private let onBroken: @Sendable () -> Void
    private let lock = NSLock()
    private var broken = false

    public init(writer: any LineWriter, onBroken: @escaping @Sendable () -> Void = {}) {
        self.writer = writer
        self.onBroken = onBroken
    }

    public func send(_ message: OutboundMessage) {
        guard let line = try? MessageCodec.line(message), !line.contains("\n") else {
            UsageLog.note("engine could not encode a \(message.type) message")
            return
        }
        lock.lock()
        guard !broken else { lock.unlock(); return }
        lock.unlock()
        do {
            try writer.write(line)
        } catch {
            lock.lock()
            let first = !broken
            broken = true
            lock.unlock()
            if first { onBroken() }
        }
    }
}

public enum StdioLoop {
    /// Starts the engine, feeds it every line until end of input or `quit`, and polls it in between.
    public static func run(engine: Engine, reader: any LineReader, pollInterval: TimeInterval = 1) async {
        let lines = AsyncStream<String> { continuation in
            let thread = Thread {
                while let line = reader.readLine() { continuation.yield(line) }
                continuation.finish()
            }
            thread.start()
        }
        await engine.start()
        let poller = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await engine.poll()
            }
        }
        defer { poller.cancel() }
        for await raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            guard await engine.handle(line: line) else { return }
        }
    }
}
