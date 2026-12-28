import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Returns a redirect instead of following it, because its address names the latest release.
public final class ReleaseHTTPClient: UsageHTTPClient {
    private let session: URLSession
    #if os(Windows)
    private let receiver = BoundedReceiver(limit: 1024 * 1024, tooLarge: URLError(.dataLengthExceedsMaximum))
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
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        #if os(Windows)
        return try await receiver.load(request, in: session)
        #else
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
        #endif
    }

    public func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.unsupportedURL)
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
