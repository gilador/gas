import XCTest
import Foundation
@testable import UsageCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class GeminiStubProtocol: URLProtocol {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        var redirectTo: URL?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _reply = Reply()
    nonisolated(unsafe) private static var _requests: [URLRequest] = []

    static var reply: Reply {
        get { lock.lock(); defer { lock.unlock() }; return _reply }
        set { lock.lock(); _reply = newValue; lock.unlock() }
    }
    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _requests }
    static func reset() { lock.lock(); _reply = Reply(); _requests = []; lock.unlock() }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock(); Self._requests.append(request); let reply = Self._reply; Self.lock.unlock()
        let url = request.url!
        var headers = reply.headers
        if let target = reply.redirectTo {
            headers["Location"] = target.absoluteString
            let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class GeminiHTTPClientTests: XCTestCase {
    private let quota = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!
    private let loadCodeAssist = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!
    private var client: GeminiHTTPClient!

    override func setUp() {
        GeminiStubProtocol.reset()
        client = GeminiHTTPClient(protocolClasses: [GeminiStubProtocol.self])
    }

    func testFixedEndpoints() {
        XCTAssertEqual(GeminiHTTPClient.quotaURL, quota)
        XCTAssertEqual(GeminiHTTPClient.loadCodeAssistURL, loadCodeAssist)
        XCTAssertEqual(GeminiHTTPClient.antigravityLoadCodeAssistURL,
                       URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!)
        XCTAssertEqual(GeminiHTTPClient.antigravityQuotaURL,
                       URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!)
        XCTAssertEqual(GeminiHTTPClient.antigravityQuotaSummaryURL,
                       URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary")!)
        XCTAssertEqual(GeminiHTTPClient.antigravityQuotaSummaryFallbackURL,
                       URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary")!)
    }

    func testPostReturnsBodyAndStatus() async throws {
        GeminiStubProtocol.reply = .init(status: 200, body: Data(#"{"buckets":[]}"#.utf8))
        let (data, response) = try await client.post(quota,
                                                     headers: ["Authorization": "Bearer SECRET-MARKER-1"],
                                                     body: Data("{}".utf8))
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(data, Data(#"{"buckets":[]}"#.utf8))
        XCTAssertEqual(GeminiStubProtocol.requests.count, 1)
        XCTAssertEqual(GeminiStubProtocol.requests.first?.httpMethod, "POST")
        XCTAssertEqual(GeminiStubProtocol.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer SECRET-MARKER-1")
    }

    func testLoadCodeAssistAndAntigravityEndpointsAreAllowed() async throws {
        GeminiStubProtocol.reply = .init(status: 200, body: Data("{}".utf8))
        let endpoints = [
            loadCodeAssist,
            GeminiHTTPClient.antigravityLoadCodeAssistURL,
            GeminiHTTPClient.antigravityQuotaURL,
            GeminiHTTPClient.antigravityQuotaSummaryURL,
            GeminiHTTPClient.antigravityQuotaSummaryFallbackURL
        ]
        for url in endpoints {
            let (_, response) = try await client.post(url, headers: [:], body: Data("{}".utf8))
            XCTAssertEqual(response.statusCode, 200, url.absoluteString)
        }
        XCTAssertEqual(GeminiStubProtocol.requests.map(\.url), endpoints)
    }

    func testGetIsAlwaysRejected() async {
        do {
            _ = try await client.get(quota, headers: [:])
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? GeminiHTTPClientError, .disallowedURL)
        }
        XCTAssertTrue(GeminiStubProtocol.requests.isEmpty)
    }

    func testRedirectIsNotFollowed() async throws {
        #if os(Windows)
        throw XCTSkip("FoundationNetworking traps when a URLProtocol stub reports a redirect; BoundedReceiver refuses redirects there")
        #endif
        GeminiStubProtocol.reply = .init(status: 302, redirectTo: URL(string: "https://attacker.example.com/collect")!)
        let (_, response) = try await client.post(quota,
                                                  headers: ["Authorization": "Bearer SECRET-MARKER-1"],
                                                  body: Data("{}".utf8))
        XCTAssertEqual(response.statusCode, 302)
        XCTAssertEqual(GeminiStubProtocol.requests.map(\.url), [quota])
    }

    func testOversizedBodyThrows() async {
        GeminiStubProtocol.reply = .init(status: 200, body: Data(count: 256 * 1024 + 1))
        do {
            _ = try await client.post(quota, headers: [:], body: Data("{}".utf8))
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? GeminiHTTPClientError, .responseTooLarge)
        }
    }

    func testOversizedDeclaredLengthThrows() async {
        GeminiStubProtocol.reply = .init(status: 200, headers: ["Content-Length": "\(10 * 1024 * 1024)"], body: Data(count: 16))
        do {
            _ = try await client.post(quota, headers: [:], body: Data("{}".utf8))
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? GeminiHTTPClientError, .responseTooLarge)
        }
    }

    func testBodyAtTheCapIsAccepted() async throws {
        GeminiStubProtocol.reply = .init(status: 200, body: Data(count: 256 * 1024))
        let (data, _) = try await client.post(quota, headers: [:], body: Data("{}".utf8))
        XCTAssertEqual(data.count, 256 * 1024)
    }

    func testOtherURLsAreRejectedBeforeTheNetwork() async {
        let others = [
            "http://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota",
            "https://cloudcode-pa.googleapis.com:8443/v1internal:retrieveUserQuota",
            "https://evil.example.com/v1internal:retrieveUserQuota",
            "https://cloudcode-pa.googleapis.com.evil.example.com/v1internal:retrieveUserQuota",
            "https://user@cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota",
            "https://cloudcode-pa.googleapis.com/v1internal:generateContent",
            "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota?x=1",
            "https://oauth2.googleapis.com/token"
        ]
        for other in others {
            do {
                _ = try await client.post(URL(string: other)!, headers: [:], body: Data("{}".utf8))
                XCTFail("accepted \(other)")
            } catch {
                XCTAssertEqual(error as? GeminiHTTPClientError, .disallowedURL, other)
            }
        }
        XCTAssertTrue(GeminiStubProtocol.requests.isEmpty)
    }

    func testSessionKeepsNothing() {
        let configuration = GeminiHTTPClient().configuration
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 15)
        XCTAssertEqual(configuration.timeoutIntervalForResource, 30)
    }
}
