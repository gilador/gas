#if os(Windows)
import Foundation
import FoundationNetworking

/// FoundationNetworking has no streaming bytes(for:), so a data delegate enforces the size cap while receiving.
final class BoundedReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Pending {
        let continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>
        var data = Data()
    }

    private let limit: Int
    private let tooLarge: Error
    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]

    init(limit: Int, tooLarge: Error) {
        self.limit = limit
        self.tooLarge = tooLarge
    }

    func load(_ request: URLRequest, in session: URLSession) async throws -> (Data, HTTPURLResponse) {
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                pending[task.taskIdentifier] = Pending(continuation: continuation)
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func take(_ task: URLSessionTask) -> Pending? {
        lock.lock()
        defer { lock.unlock() }
        return pending.removeValue(forKey: task.taskIdentifier)
    }

    private func refuse(_ task: URLSessionTask) {
        take(task)?.continuation.resume(throwing: tooLarge)
        task.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard response.expectedContentLength <= limit else {
            completionHandler(.cancel)
            // FoundationNetworking ignores the disposition, so the task is cancelled directly.
            refuse(dataTask)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard let received = pending[dataTask.taskIdentifier]?.data.count else {
            lock.unlock()
            return
        }
        guard received + data.count <= limit else {
            lock.unlock()
            refuse(dataTask)
            return
        }
        pending[dataTask.taskIdentifier]?.data.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let entry = take(task) else { return }
        if let error { return entry.continuation.resume(throwing: error) }
        guard let http = task.response as? HTTPURLResponse else {
            return entry.continuation.resume(throwing: URLError(.badServerResponse))
        }
        guard http.expectedContentLength <= limit else {
            return entry.continuation.resume(throwing: tooLarge)
        }
        entry.continuation.resume(returning: (entry.data, http))
    }
}
#endif
