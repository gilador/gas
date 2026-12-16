import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum GrokHTTPClientError: Error, Equatable {
    case disallowedURL
    case responseTooLarge
}

public final class GrokHTTPClient: UsageHTTPClient {
    public static let billingURL = URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!
    static let maximumBodySize = 256 * 1024

    private let session: URLSession
    private let endpoint: URL
    #if os(Windows)
    private let receiver = BoundedReceiver(limit: GrokHTTPClient.maximumBodySize)
    #endif

    public convenience init() {
        self.init(protocolClasses: nil)
    }

    init(protocolClasses: [AnyClass]?, endpoint: URL = GrokHTTPClient.billingURL) {
        self.endpoint = endpoint
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        #if os(Windows)
        session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        #else
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
        #endif
    }

    deinit { session.finishTasksAndInvalidate() }

    var configuration: URLSessionConfiguration { session.configuration }

    public func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        guard url.absoluteString == Self.billingURL.absoluteString else { throw GrokHTTPClientError.disallowedURL }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        #if os(Windows)
        // FoundationNetworking has no streaming bytes(for:), so a data delegate enforces the cap while receiving.
        return try await receiver.load(request, in: session)
        #else
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            bytes.task.cancel()
            throw URLError(.badServerResponse)
        }
        guard http.expectedContentLength <= Self.maximumBodySize else {
            bytes.task.cancel()
            throw GrokHTTPClientError.responseTooLarge
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < Self.maximumBodySize else {
                bytes.task.cancel()
                throw GrokHTTPClientError.responseTooLarge
            }
            data.append(byte)
        }
        return (data, http)
        #endif
    }
}

#if os(Windows)
private final class BoundedReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Pending {
        let continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>
        var data = Data()
    }

    private let limit: Int
    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]

    init(limit: Int) {
        self.limit = limit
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
        take(task)?.continuation.resume(throwing: GrokHTTPClientError.responseTooLarge)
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
            return entry.continuation.resume(throwing: GrokHTTPClientError.responseTooLarge)
        }
        entry.continuation.resume(returning: (entry.data, http))
    }
}
#else
private final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
#endif
