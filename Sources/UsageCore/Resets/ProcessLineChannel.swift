#if !os(Windows)
import Foundation

public final class ProcessLineChannel: LineChannel, @unchecked Sendable {
    enum Failure: Error { case closed }

    private static let exitGrace: TimeInterval = 0.5
    private static let killGrace: TimeInterval = 0.5

    private let queue = DispatchQueue(label: "gas.process-line-channel")
    private let process = Process()
    private let inbox = LineInbox()
    private var input: FileHandle?
    private var source: DispatchSourceRead?
    private var running = false
    private var closing = false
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
                inbox.close()
                return
            }
            running = true
            input = writeEnd
            startReading(outputPipe.fileHandleForReading)
        }
    }

    deinit {
        inbox.close()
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
        await inbox.nextLine(before: deadline)
    }

    public func close() async {
        await withCheckedContinuation { continuation in
            queue.async {
                try? self.input?.close()
                self.input = nil
                self.inbox.close()
                guard self.running else {
                    self.endOutput()
                    continuation.resume()
                    return
                }
                self.closers.append(continuation)
                guard !self.closing else { return }
                self.closing = true
                // The CLI may still be writing its own files, such as a renewed sign-in.
                self.queue.asyncAfter(deadline: .now() + Self.exitGrace) {
                    if self.running { Self.end(self.process) }
                }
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
        if closing { endOutput() }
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
        guard source != nil else { return }
        var buffer = [UInt8](repeating: 0, count: 65536)
        let count = read(descriptor, &buffer, buffer.count)
        if count < 0, errno == EINTR { return }
        guard count > 0 else { return endOutput() }
        // While it closes, the output is read and dropped: a closed pipe would end the child early.
        if !inbox.receive(Data(buffer.prefix(count))), !closing { endOutput() }
    }

    private func endOutput() {
        inbox.end()
        source?.cancel()
        source = nil
    }
}
#endif
