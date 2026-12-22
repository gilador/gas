#if !os(Windows)
import Foundation

public final class ProcessLineChannel: LineChannel, @unchecked Sendable {
    enum Failure: Error { case closed }

    private static let lineLimit = 1_000_000
    private static let killGrace: TimeInterval = 0.5

    private let queue = DispatchQueue(label: "gas.process-line-channel")
    private let process = Process()
    private var input: FileHandle?
    private var source: DispatchSourceRead?
    private var partial = Data()
    private var lines: [String] = []
    private var outputEnded = false
    private var running = false
    private var reader: (id: UUID, continuation: CheckedContinuation<String?, Never>)?
    private var closers: [CheckedContinuation<Void, Never>] = []

    public init(executable: URL, arguments: [String], environment: [String: String]) {
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            queue.async { self.childExited() }
        }
        let writeEnd = inputPipe.fileHandleForWriting
        // Without these a write to a dead child raises SIGPIPE, and one to a stuck child never returns.
        _ = fcntl(writeEnd.fileDescriptor, F_SETNOSIGPIPE, 1)
        _ = fcntl(writeEnd.fileDescriptor, F_SETFL, O_NONBLOCK)
        queue.sync {
            do {
                try process.run()
            } catch {
                outputEnded = true
                return
            }
            running = true
            input = writeEnd
            startReading(outputPipe.fileHandleForReading)
        }
    }

    deinit {
        answerReader(nil)
        source?.cancel()
        try? input?.close()
        if running { Self.end(process) }
    }

    public func send(_ line: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { continuation.resume(with: Result { try self.write(Data((line + "\n").utf8)) }) }
        }
    }

    public func nextLine(before deadline: Date) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let remaining = deadline.timeIntervalSinceNow
                if remaining > 0, !lines.isEmpty {
                    continuation.resume(returning: lines.removeFirst())
                    return
                }
                guard remaining > 0, !outputEnded else {
                    continuation.resume(returning: nil)
                    return
                }
                answerReader(nil)
                let id = UUID()
                reader = (id, continuation)
                queue.asyncAfter(wallDeadline: .now() + remaining) { [weak self] in
                    if let self, reader?.id == id { answerReader(nil) }
                }
            }
        }
    }

    public func close() async {
        await withCheckedContinuation { continuation in
            queue.async {
                try? self.input?.close()
                self.input = nil
                self.lines = []
                self.endOutput()
                guard self.running else {
                    continuation.resume()
                    return
                }
                self.closers.append(continuation)
                Self.end(self.process)
            }
        }
    }

    private static func end(_ process: Process) {
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + killGrace) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private func childExited() {
        running = false
        closers.forEach { $0.resume() }
        closers = []
    }

    private func write(_ data: Data) throws {
        guard let input else { throw Failure.closed }
        var rest = data[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { Foundation.write(input.fileDescriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                throw Failure.closed
            }
            rest = rest.dropFirst(count)
        }
    }

    private func startReading(_ handle: FileHandle) {
        let source = DispatchSource.makeReadSource(fileDescriptor: handle.fileDescriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.readAvailable(handle.fileDescriptor) }
        source.setCancelHandler { try? handle.close() }
        self.source = source
        source.activate()
    }

    private func readAvailable(_ descriptor: Int32) {
        guard !outputEnded else { return }
        var buffer = [UInt8](repeating: 0, count: 65536)
        let count = read(descriptor, &buffer, buffer.count)
        if count < 0, errno == EINTR { return }
        guard count > 0 else { return endOutput() }
        partial.append(contentsOf: buffer.prefix(count))
        while let newline = partial.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(String(decoding: partial[..<newline], as: UTF8.self))
            partial = Data(partial[partial.index(after: newline)...])
        }
        if partial.count > Self.lineLimit { endOutput() }
        if reader != nil, !lines.isEmpty { answerReader(lines.removeFirst()) }
    }

    private func endOutput() {
        outputEnded = true
        source?.cancel()
        source = nil
        partial = Data()
        if lines.isEmpty { answerReader(nil) }
    }

    private func answerReader(_ line: String?) {
        reader?.continuation.resume(returning: line)
        reader = nil
    }
}
#endif
