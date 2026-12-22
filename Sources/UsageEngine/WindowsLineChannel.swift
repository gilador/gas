#if os(Windows)
import Foundation
import UsageCore

/// `ProcessLineChannel` for Windows, over a hidden child in a job that ends with the engine.
final class WindowsLineChannel: LineChannel, @unchecked Sendable {
    enum Failure: Error { case closed }

    private static let killGrace: TimeInterval = 0.5

    private let queue = DispatchQueue(label: "gas.windows-line-channel")
    private let inbox = LineInbox()
    private let child: HiddenChild?

    init(executable: URL, arguments: [String], environment: [String: String]) {
        child = HiddenChild.start(executable: executable, arguments: arguments, environment: environment,
                                  captureOutput: true, pipeInput: true)
        guard let child else {
            inbox.close()
            return
        }
        Thread { [inbox] in
            child.readOutput { inbox.receive($0) }
            inbox.end()
        }.start()
    }

    deinit {
        inbox.close()
        child?.closeInput()
        child?.endTree()
    }

    func send(_ line: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                if self.child?.write(Data((line + "\n").utf8)) == true {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: Failure.closed)
                }
            }
        }
    }

    func nextLine(before deadline: Date) async -> String? {
        await inbox.nextLine(before: deadline)
    }

    func close() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.inbox.close()
                self.child?.closeInput()
                // The CLI may still be writing its own files, such as a renewed sign-in.
                _ = self.child?.wait(timeout: Self.killGrace)
                self.child?.endTree()
                continuation.resume()
            }
        }
    }
}
#endif
