import Foundation

public struct ProcessOutput {
    public let exitCode: Int32?
    public let output: String

    public init(exitCode: Int32?, output: String) {
        self.exitCode = exitCode
        self.output = output
    }
}

public enum ProcessRunner {
    private final class ProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        func set(_ process: Process) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if cancelled { return false }
            self.process = process
            return true
        }

        var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let current = process
            lock.unlock()
            if let current, current.isRunning { current.terminate() }
        }
    }

    public static func run(executable: URL, arguments: [String], timeout: TimeInterval,
                           captureOutput: Bool = false, environment: [String: String]? = nil) async -> ProcessOutput {
        let box = ProcessBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let process = Process()
                    process.executableURL = executable
                    process.arguments = arguments
                    if let environment { process.environment = environment }
                    process.currentDirectoryURL = FileManager.default.temporaryDirectory
                    process.standardInput = FileHandle.nullDevice
                    let pipe = Pipe()
                    process.standardOutput = captureOutput ? pipe : FileHandle.nullDevice
                    process.standardError = captureOutput ? pipe : FileHandle.nullDevice
                    guard box.set(process) else {
                        continuation.resume(returning: ProcessOutput(exitCode: nil, output: ""))
                        return
                    }
                    do {
                        try process.run()
                    } catch {
                        continuation.resume(returning: ProcessOutput(exitCode: nil, output: ""))
                        return
                    }
                    if captureOutput { try? pipe.fileHandleForWriting.close() }
                    if box.isCancelled, process.isRunning {
                        process.terminate()
                    }
                    let timeoutWork = DispatchWorkItem {
                        if process.isRunning { process.terminate() }
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
                    let data = captureOutput ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
                    process.waitUntilExit()
                    timeoutWork.cancel()
                    let code = process.terminationReason == .exit ? process.terminationStatus : nil
                    continuation.resume(returning: ProcessOutput(exitCode: code, output: String(decoding: data, as: UTF8.self)))
                }
            }
        } onCancel: {
            box.cancel()
        }
    }

    public static func start(executable: URL, arguments: [String]) -> Process? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return process
        } catch {
            return nil
        }
    }
}
