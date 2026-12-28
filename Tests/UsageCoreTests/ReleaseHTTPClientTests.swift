import XCTest
import Foundation
@testable import UsageCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ReleaseHTTPClientTests: XCTestCase {
    private let page = ReleaseClient.latestPageURL
    private let tag = URL(string: "https://github.com/gilador/gas/releases/tag/v1.0.24")!

    override func setUp() { GrokStubProtocol.reset() }

    func testReturnsBodyAndStatus() async throws {
        GrokStubProtocol.reply = .init(status: 200, body: Data("{}".utf8))
        let (data, response) = try await ReleaseHTTPClient(protocolClasses: [GrokStubProtocol.self]).get(page, headers: ["User-Agent": "gas/1.0.23"])
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(data, Data("{}".utf8))
        XCTAssertEqual(GrokStubProtocol.requests.first?.value(forHTTPHeaderField: "User-Agent"), "gas/1.0.23")
    }

    func testARedirectIsReturnedAndNotFollowed() async throws {
        #if !canImport(Darwin)
        throw XCTSkip("FoundationNetworking traps when a URLProtocol stub reports a redirect; ReleaseHTTPClientLoopbackTests covers it")
        #endif
        GrokStubProtocol.reply = .init(status: 302, redirectTo: tag)
        let (_, response) = try await ReleaseHTTPClient(protocolClasses: [GrokStubProtocol.self]).get(page, headers: [:])
        XCTAssertEqual(response.statusCode, 302)
        XCTAssertEqual(response.value(forHTTPHeaderField: "Location"), tag.absoluteString)
        XCTAssertEqual(GrokStubProtocol.requests.map(\.url), [page])
    }

    func testSessionKeepsNothing() {
        let configuration = ReleaseHTTPClient().configuration
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 15)
        XCTAssertEqual(configuration.timeoutIntervalForResource, 30)
    }
}

#if os(Windows)
final class ReleaseHTTPClientLoopbackTests: XCTestCase {
    func testARedirectIsReturnedAndNotFollowed() async throws {
        let second = try LoopbackHTTPServer { _, connection in
            _ = connection.send(LoopbackHTTPServer.response(status: 200, reason: "OK", headers: ["Content-Length": "0"]))
        }
        defer { second.stop() }
        let target = "\(second.baseURL)/tag/v1.0.24"
        let first = try LoopbackHTTPServer { _, connection in
            _ = connection.send(LoopbackHTTPServer.response(status: 302, reason: "Found", headers: ["Location": target, "Content-Length": "0"]))
        }
        defer { first.stop() }
        let (_, response) = try await ReleaseHTTPClient().get(URL(string: "\(first.baseURL)/latest")!, headers: [:])
        XCTAssertEqual(response.statusCode, 302)
        XCTAssertEqual(response.value(forHTTPHeaderField: "Location"), target)
        XCTAssertTrue(second.requests.isEmpty)
    }
}
#endif
