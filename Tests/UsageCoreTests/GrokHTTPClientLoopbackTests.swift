#if os(Windows)
import XCTest
import Foundation
@testable import UsageCore
import FoundationNetworking

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool { lock.lock(); defer { lock.unlock() }; return _value }
    func set() { lock.lock(); _value = true; lock.unlock() }
}

final class GrokHTTPClientLoopbackTests: XCTestCase {
    private let billing = URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!
    private let token = "Bearer SECRET-MARKER-1"
    private var servers: [LoopbackHTTPServer] = []

    override func tearDown() {
        servers.forEach { $0.stop() }
        servers = []
    }

    private func server(_ responder: @escaping LoopbackHTTPServer.Responder) throws -> LoopbackHTTPServer {
        let server = try LoopbackHTTPServer(responder: responder)
        servers.append(server)
        return server
    }

    private func client(for server: LoopbackHTTPServer) -> GrokHTTPClient {
        GrokHTTPClient(protocolClasses: nil, endpoint: URL(string: "\(server.baseURL)/v1/billing?format=credits")!)
    }

    private func redirecting(status: Int, to target: LoopbackHTTPServer) throws -> LoopbackHTTPServer {
        try server { _, connection in
            _ = connection.send(LoopbackHTTPServer.response(status: status, reason: "Redirect",
                                                 headers: ["Location": "\(target.baseURL)/collect", "Content-Length": "0"]))
        }
    }

    private func collector() throws -> LoopbackHTTPServer {
        try server { _, connection in
            _ = connection.send(LoopbackHTTPServer.response(status: 200, reason: "OK", headers: ["Content-Length": "2"], body: Data("{}".utf8)))
        }
    }

    func testAPlainSessionFollowsTheRedirectSoTheHarnessCanSeeIt() async throws {
        let second = try collector()
        let first = try redirecting(status: 302, to: second)
        var request = URLRequest(url: URL(string: "\(first.baseURL)/v1/billing")!)
        request.setValue(token, forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(second.requests.count, 1)
    }

    func testRedirectIsNotFollowedAndTheTokenStaysOnTheFirstHost() async throws {
        for status in [301, 302, 303, 307, 308] {
            let second = try collector()
            let first = try redirecting(status: status, to: second)
            let (_, response) = try await client(for: first).get(billing, headers: ["Authorization": token])
            XCTAssertEqual(response.statusCode, status)
            XCTAssertEqual(first.requests.count, 1, "\(status)")
            XCTAssertTrue(first.requests.first?.contains("SECRET-MARKER-1") ?? false, "\(status)")
            XCTAssertTrue(second.requests.isEmpty, "\(status)")
        }
    }

    func testTheSeamStillOnlyAcceptsTheBillingURL() async throws {
        let first = try collector()
        do {
            _ = try await client(for: first).get(URL(string: "\(first.baseURL)/v1/billing?format=credits")!, headers: [:])
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? GrokHTTPClientError, .disallowedURL)
        }
        XCTAssertTrue(first.requests.isEmpty)
    }

    func testOversizedStreamedBodyIsCancelledWhileReceiving() async throws {
        let closedEarly = Flag()
        let first = try server { _, connection in
            guard connection.send(LoopbackHTTPServer.response(status: 200, reason: "OK", body: Data(count: 512 * 1024))) else { return }
            if connection.peerClosed(10) { closedEarly.set() }
        }
        let start = Date()
        do {
            _ = try await client(for: first).get(billing, headers: [:])
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? GrokHTTPClientError, .responseTooLarge)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        first.stop()
        XCTAssertTrue(closedEarly.value)
    }

    func testOversizedDeclaredLengthIsRefusedBeforeTheBody() async throws {
        let first = try server { _, connection in
            _ = connection.send(LoopbackHTTPServer.response(status: 200, reason: "OK", headers: ["Content-Length": "\(10 * 1024 * 1024)"],
                                                 body: Data(count: 16)))
            _ = connection.peerClosed(5)
        }
        do {
            _ = try await client(for: first).get(billing, headers: [:])
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? GrokHTTPClientError, .responseTooLarge)
        }
    }

    func testBodyAtTheCapIsAcceptedOverTheNetwork() async throws {
        let body = Data(repeating: 0x41, count: 256 * 1024)
        let first = try server { _, connection in
            _ = connection.send(LoopbackHTTPServer.response(status: 200, reason: "OK", body: body))
        }
        let (data, response) = try await client(for: first).get(billing, headers: [:])
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(data, body)
    }

    func testOneByteOverTheCapIsRefusedOverTheNetwork() async throws {
        let first = try server { _, connection in
            _ = connection.send(LoopbackHTTPServer.response(status: 200, reason: "OK", body: Data(count: 256 * 1024 + 1)))
        }
        do {
            _ = try await client(for: first).get(billing, headers: [:])
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? GrokHTTPClientError, .responseTooLarge)
        }
    }
}
#endif
