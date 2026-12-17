import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import UsageCore
@testable import UsageEngine

final class StreamingStubProtocol: URLProtocol {
    struct Reply {
        var chunks = 0
        var chunkSize = 1024
        var contentLength: Int?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _reply = Reply()
    nonisolated(unsafe) private static var _sent = 0
    nonisolated(unsafe) private static var _finished = false
    private let stopped = NSLock()
    nonisolated(unsafe) private var isStopped = false

    static func reset(_ reply: Reply) { lock.lock(); _reply = reply; _sent = 0; _finished = false; lock.unlock() }
    static var sent: Int { lock.lock(); defer { lock.unlock() }; return _sent }
    static var finished: Bool { lock.lock(); defer { lock.unlock() }; return _finished }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock(); let reply = Self._reply; Self.lock.unlock()
        var headers: [String: String] = [:]
        if let length = reply.contentLength { headers["Content-Length"] = "\(length)" }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        DispatchQueue.global().async { [self] in
            for _ in 0..<reply.chunks {
                Thread.sleep(forTimeInterval: 0.01)
                stopped.lock(); let stop = isStopped; stopped.unlock()
                if stop { break }
                Self.lock.lock(); Self._sent += 1; Self.lock.unlock()
                client?.urlProtocol(self, didLoad: Data(repeating: 0x41, count: reply.chunkSize))
            }
            stopped.lock(); let stop = isStopped; stopped.unlock()
            if !stop { client?.urlProtocolDidFinishLoading(self) }
            Self.lock.lock(); Self._finished = true; Self.lock.unlock()
        }
    }

    override func stopLoading() {
        stopped.lock(); isStopped = true; stopped.unlock()
    }
}

final class UpdateFetchTests: XCTestCase {
    private let url = URL(string: ReleaseClient.downloadPrefix + "v1.3.0/gas-1.3.0-windows-x64.exe")!

    private func fetch(limit: Int) -> UpdateDownloader.Fetch {
        UpdateFetch.live(protocolClasses: [StreamingStubProtocol.self], limit: { _ in limit })
    }

    private func waitForTheStub() async {
        for _ in 0..<500 where !StreamingStubProtocol.finished {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testADownloadWithinTheLimitIsReturnedWhole() async throws {
        StreamingStubProtocol.reset(.init(chunks: 4, chunkSize: 1024))
        let data = try await fetch(limit: 4096)(url)
        XCTAssertEqual(data, Data(repeating: 0x41, count: 4096))
    }

    func testTheLimitStopsTheDownloadWhileTheBytesArrive() async {
        StreamingStubProtocol.reset(.init(chunks: 200, chunkSize: 1024))
        do {
            _ = try await fetch(limit: 4096)(url)
            XCTFail("expected the limit to stop the download")
        } catch {}
        await waitForTheStub()
        XCTAssertLessThan(StreamingStubProtocol.sent, 50)
    }

    func testADeclaredLengthOverTheLimitIsRefusedBeforeTheBody() async {
        StreamingStubProtocol.reset(.init(chunks: 200, chunkSize: 1024, contentLength: 200 * 1024))
        do {
            _ = try await fetch(limit: 4096)(url)
            XCTFail("expected the declared length to be refused")
        } catch {}
        await waitForTheStub()
        XCTAssertLessThan(StreamingStubProtocol.sent, 5)
    }
}
