import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum GeminiHTTPClientError: Error, Equatable {
    case disallowedURL
    case responseTooLarge
}

public final class GeminiHTTPClient: UsageHTTPClient {
    public static let quotaURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!
    public static let loadCodeAssistURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!
    public static let antigravityLoadCodeAssistURL = URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!
    public static let antigravityQuotaURL = URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!
    public static let antigravityQuotaSummaryURL = URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary")!
    public static let antigravityQuotaSummaryFallbackURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary")!
    static let maximumBodySize = 256 * 1024

    private let session: URLSession
    #if os(Windows)
    private let receiver = BoundedReceiver(limit: GeminiHTTPClient.maximumBodySize, tooLarge: GeminiHTTPClientError.responseTooLarge)
    #endif

    public convenience init() {
        self.init(protocolClasses: nil)
    }

    init(protocolClasses: [AnyClass]?) {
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
        throw GeminiHTTPClientError.disallowedURL
    }

    public func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        guard let endpoint = Self.allowedEndpoint(for: url) else { throw GeminiHTTPClientError.disallowedURL }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.httpShouldHandleCookies = false
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        #if os(Windows)
        return try await receiver.load(request, in: session)
        #else
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            bytes.task.cancel()
            throw URLError(.badServerResponse)
        }
        guard http.expectedContentLength <= Self.maximumBodySize else {
            bytes.task.cancel()
            throw GeminiHTTPClientError.responseTooLarge
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < Self.maximumBodySize else {
                bytes.task.cancel()
                throw GeminiHTTPClientError.responseTooLarge
            }
            data.append(byte)
        }
        return (data, http)
        #endif
    }

    private static func allowedEndpoint(for url: URL) -> URL? {
        switch url.absoluteString {
        case quotaURL.absoluteString: return quotaURL
        case loadCodeAssistURL.absoluteString: return loadCodeAssistURL
        case antigravityLoadCodeAssistURL.absoluteString: return antigravityLoadCodeAssistURL
        case antigravityQuotaURL.absoluteString: return antigravityQuotaURL
        case antigravityQuotaSummaryURL.absoluteString: return antigravityQuotaSummaryURL
        case antigravityQuotaSummaryFallbackURL.absoluteString: return antigravityQuotaSummaryFallbackURL
        default: return nil
        }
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
