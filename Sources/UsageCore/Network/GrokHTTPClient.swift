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
    private let receiver = BoundedReceiver(limit: GrokHTTPClient.maximumBodySize, tooLarge: GrokHTTPClientError.responseTooLarge)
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

    public func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        throw GrokHTTPClientError.disallowedURL
    }
}

#if !os(Windows)
private final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
#endif
