import Foundation
@testable import UsageCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct StubTokenReader: TokenReader, @unchecked Sendable {
    let result: Result<ClaudeToken, Error>
    func readClaudeToken() throws -> ClaudeToken { try result.get() }
}

final class StubHTTPClient: UsageHTTPClient, @unchecked Sendable {
    let data: Data
    let statusCode: Int
    init(data: Data, statusCode: Int) {
        self.data = data
        self.statusCode = statusCode
    }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        let resp = HTTPURLResponse(url: url, statusCode: statusCode,
                                   httpVersion: nil, headerFields: nil)!
        return (data, resp)
    }
    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        let resp = HTTPURLResponse(url: url, statusCode: statusCode,
                                   httpVersion: nil, headerFields: nil)!
        return (data, resp)
    }
}

/// An HTTP client that always throws the given error (e.g. a URLError for offline).
struct ThrowingHTTPClient: UsageHTTPClient, @unchecked Sendable {
    let error: Error
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        throw error
    }
    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        throw error
    }
}

struct StubError: Error {}

/// Records every request; returns the configured body and status.
final class SpyHTTPClient: UsageHTTPClient, @unchecked Sendable {
    struct Call {
        let url: URL
        let headers: [String: String]
        let method: String
        let body: Data?
    }
    private let lock = NSLock()
    private var _calls: [Call] = []
    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return _calls }
    let data: Data
    let statusCode: Int
    let responseHeaders: [String: String]
    init(data: Data = Data(), statusCode: Int = 200, responseHeaders: [String: String] = [:]) {
        self.data = data
        self.statusCode = statusCode
        self.responseHeaders = responseHeaders
    }
    private func record(_ call: Call) {
        lock.lock(); defer { lock.unlock() }
        _calls.append(call)
    }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        record(Call(url: url, headers: headers, method: "GET", body: nil))
        let resp = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: responseHeaders)!
        return (data, resp)
    }
    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        record(Call(url: url, headers: headers, method: "POST", body: body))
        let resp = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: responseHeaders)!
        return (data, resp)
    }
}

struct StubUsageProvider: UsageProvider, @unchecked Sendable {
    let id: ProviderID
    let result: Result<UsageSnapshot, Error>
    var delay: TimeInterval = 0
    var minimumInterval: TimeInterval = 0
    var manualMinimumInterval: TimeInterval = 60
    func fetch() async throws -> FetchOutcome {
        if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        return FetchOutcome(snapshot: try result.get(), requestSent: true)
    }
}

struct StubCodexAuthReader: CodexAuthReader, @unchecked Sendable {
    let result: Result<CodexAuth, Error>
    func readCodexAuth() throws -> CodexAuth { try result.get() }
}

final class CountingUsageProvider: UsageProvider, @unchecked Sendable {
    let id: ProviderID
    let result: Result<UsageSnapshot, Error>
    let minimumInterval: TimeInterval
    let manualMinimumInterval: TimeInterval
    var fingerprint: String?
    var sentFingerprint: String?
    var requestSent = true
    private let lock = NSLock()
    private var _calls = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return _calls }
    init(id: ProviderID, result: Result<UsageSnapshot, Error>, minimumInterval: TimeInterval = 0,
         manualMinimumInterval: TimeInterval = 60) {
        self.id = id
        self.result = result
        self.minimumInterval = minimumInterval
        self.manualMinimumInterval = manualMinimumInterval
    }
    private func recordCall() {
        lock.lock(); defer { lock.unlock() }
        _calls += 1
    }
    func fetch() async throws -> FetchOutcome {
        recordCall()
        return FetchOutcome(snapshot: try result.get(), requestSent: requestSent, credentialFingerprint: sentFingerprint)
    }
    func credentialFingerprint() -> String? { fingerprint }
}

/// Returns the results in order, then repeats the last one.
final class SequenceTokenReader: TokenReader, @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Result<ClaudeToken, Error>]
    init(_ results: [Result<ClaudeToken, Error>]) { self.results = results }
    func readClaudeToken() throws -> ClaudeToken {
        lock.lock()
        let result = results.count > 1 ? results.removeFirst() : results[0]
        lock.unlock()
        return try result.get()
    }
}

final class SequenceCodexAuthReader: CodexAuthReader, @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Result<CodexAuth, Error>]
    init(_ results: [Result<CodexAuth, Error>]) { self.results = results }
    func readCodexAuth() throws -> CodexAuth {
        lock.lock()
        let result = results.count > 1 ? results.removeFirst() : results[0]
        lock.unlock()
        return try result.get()
    }
}

final class StubRenewer: TokenRenewer, @unchecked Sendable {
    let isEnabled: Bool
    private let result: RenewResult
    private let lock = NSLock()
    private var _calls = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return _calls }
    init(isEnabled: Bool = true, result: RenewResult) {
        self.isEnabled = isEnabled
        self.result = result
    }
    func renew() async -> RenewResult {
        lock.lock(); _calls += 1; lock.unlock()
        return result
    }
}

/// Answers with the given statuses in order, then repeats the last; records the Authorization header.
final class SequenceHTTPClient: UsageHTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [Int]
    private let data: Data
    private var _authorizations: [String?] = []
    var authorizations: [String?] { lock.lock(); defer { lock.unlock() }; return _authorizations }
    init(statuses: [Int], data: Data = Data()) {
        self.statuses = statuses
        self.data = data
    }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        respond(url, headers: headers)
    }
    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        respond(url, headers: headers)
    }
    private func respond(_ url: URL, headers: [String: String]) -> (Data, HTTPURLResponse) {
        lock.lock()
        _authorizations.append(headers["Authorization"])
        let status = statuses.count > 1 ? statuses.removeFirst() : statuses[0]
        lock.unlock()
        return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

struct StubGrokAuthReader: GrokAuthReader, @unchecked Sendable {
    let result: Result<GrokAuth, Error>
    func readGrokAuth() throws -> GrokAuth { try result.get() }
}

struct StubGeminiAuthReader: GeminiAuthReader, @unchecked Sendable {
    let result: Result<GeminiAuth, Error>
    func readGeminiAuth() throws -> GeminiAuth { try result.get() }
}

final class RoutingHTTPClient: UsageHTTPClient, @unchecked Sendable {
    struct Call {
        let url: URL
        let headers: [String: String]
        let method: String
        let body: Data?
    }
    private let lock = NSLock()
    private var _calls: [Call] = []
    private let handler: @Sendable (Call) throws -> (Data, Int, [String: String])
    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return _calls }

    init(handler: @escaping @Sendable (Call) throws -> (Data, Int, [String: String])) {
        self.handler = handler
    }

    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        try dispatch(Call(url: url, headers: headers, method: "GET", body: nil))
    }

    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        try dispatch(Call(url: url, headers: headers, method: "POST", body: body))
    }

    private func dispatch(_ call: Call) throws -> (Data, HTTPURLResponse) {
        lock.lock(); _calls.append(call); lock.unlock()
        let (data, status, responseHeaders) = try handler(call)
        let response = HTTPURLResponse(url: call.url, statusCode: status, httpVersion: nil, headerFields: responseHeaders)!
        return (data, response)
    }
}
