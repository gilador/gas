import XCTest
@testable import UsageCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class FakeTransport: AnalyticsTransport, @unchecked Sendable {
    var status = 200
    var error: Error?
    private(set) var lastURL: URL?
    private(set) var lastBody: Data?

    func post(_ url: URL, body: Data) async throws -> HTTPURLResponse {
        lastURL = url
        lastBody = body
        if let error { throw error }
        return HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
    }
}

final class AnalyticsClientTests: XCTestCase {
    private let body = Data(#"{"marker":"SECRET-BODY-MARKER"}"#.utf8)

    func testPostsToFixedEndpoint() async {
        let transport = FakeTransport()
        _ = await AnalyticsClient(transport: transport).send(body)
        XCTAssertEqual(transport.lastURL?.absoluteString, "https://eu.i.posthog.com/batch/")
        XCTAssertEqual(transport.lastBody, body)
    }

    func testTrueOn200() async {
        let transport = FakeTransport()
        let sent = await AnalyticsClient(transport: transport).send(body)
        XCTAssertTrue(sent)
    }

    func testFalseOn500() async {
        let transport = FakeTransport()
        transport.status = 500
        let sent = await AnalyticsClient(transport: transport).send(body)
        XCTAssertFalse(sent)
        XCTAssertTrue(UsageLog.recentLines().last?.hasSuffix("analytics HTTP 500 server_error") == true)
    }

    func testFalseOnURLError() async {
        let transport = FakeTransport()
        transport.error = URLError(.notConnectedToInternet)
        let sent = await AnalyticsClient(transport: transport).send(body)
        XCTAssertFalse(sent)
        XCTAssertTrue(UsageLog.recentLines().last?.hasSuffix("analytics network error -1009") == true)
    }

    func testFalseOnOtherErrorLogsMinusOne() async {
        let transport = FakeTransport()
        transport.error = CocoaError(.fileReadUnknown)
        let sent = await AnalyticsClient(transport: transport).send(body)
        XCTAssertFalse(sent)
        XCTAssertTrue(UsageLog.recentLines().last?.hasSuffix("analytics network error -1") == true)
    }

    func testFailureLogNeverContainsBody() async {
        let transport = FakeTransport()
        transport.status = 400
        _ = await AnalyticsClient(transport: transport).send(body)
        let lines = UsageLog.recentLines()
        XCTAssertTrue(lines.last?.hasSuffix("analytics HTTP 400 client_error") == true)
        XCTAssertFalse(lines.contains { $0.contains("SECRET-BODY-MARKER") })
    }
}
