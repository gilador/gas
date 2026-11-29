import XCTest
import Foundation
@testable import UsageCore

enum CredentialOutcome: CaseIterable {
    case valid, expired, notFound, accessDenied, malformed
}

struct ProviderContractSubject {
    let expectedID: ProviderID
    let validFixture: String
    let expectedLimitCount: Int
    let make: (_ credential: CredentialOutcome, _ client: UsageHTTPClient) -> any UsageProvider
}

/// Guarantees every UsageProvider must honor; each check is called from a per-provider test class.
enum UsageProviderContract {
    static let token = "contract-token"
    static let warning = 80.0
    static let critical = 95.0

    private static func fixture(_ s: ProviderContractSubject) throws -> Data {
        try Fixtures.data(s.validFixture)
    }

    /// C1: fetch() never throws — every failure becomes a FetchStatus.
    static func c1NeverThrows(_ s: ProviderContractSubject,
                              file: StaticString = #filePath, line: UInt = #line) async {
        let clients: [UsageHTTPClient] = [
            SpyHTTPClient(data: (try? fixture(s)) ?? Data(), statusCode: 200),
            SpyHTTPClient(statusCode: 401), SpyHTTPClient(statusCode: 429),
            SpyHTTPClient(statusCode: 500), SpyHTTPClient(data: "{".data(using: .utf8)!, statusCode: 200),
            ThrowingHTTPClient(error: URLError(.notConnectedToInternet)),
            ThrowingHTTPClient(error: StubError())
        ]
        for outcome in CredentialOutcome.allCases {
            for client in clients {
                do { _ = try await s.make(outcome, client).fetch().snapshot }
                catch { XCTFail("threw for \(outcome) / \(type(of: client)): \(error)", file: file, line: line) }
            }
        }
    }

    /// C2: snapshot.provider == provider.id.
    static func c2ProviderIDMatches(_ s: ProviderContractSubject,
                                    file: StaticString = #filePath, line: UInt = #line) async throws {
        let p = s.make(.valid, SpyHTTPClient(data: try fixture(s), statusCode: 200))
        XCTAssertEqual(p.id, s.expectedID, file: file, line: line)
        let snap = try await p.fetch().snapshot
        XCTAssertEqual(snap.provider, s.expectedID, file: file, line: line)
    }

    /// C3: any non-.ok status ⇒ no limits.
    static func c3NonOkHasNoLimits(_ s: ProviderContractSubject,
                                   file: StaticString = #filePath, line: UInt = #line) async throws {
        let cases: [(CredentialOutcome, UsageHTTPClient)] = [
            (.notFound, SpyHTTPClient()), (.expired, SpyHTTPClient()),
            (.accessDenied, SpyHTTPClient()), (.malformed, SpyHTTPClient()),
            (.valid, SpyHTTPClient(statusCode: 401)), (.valid, SpyHTTPClient(statusCode: 500)),
            (.valid, ThrowingHTTPClient(error: URLError(.timedOut))),
            (.valid, SpyHTTPClient(data: "{".data(using: .utf8)!, statusCode: 200))
        ]
        for (outcome, client) in cases {
            let snap = try await s.make(outcome, client).fetch().snapshot
            XCTAssertNotEqual(snap.status, .ok, "\(outcome)", file: file, line: line)
            XCTAssertTrue(snap.limits.isEmpty, "\(outcome) \(type(of: client))", file: file, line: line)
        }
    }

    /// C4: valid fixture ⇒ expected limit count and severities derived from thresholds.
    static func c4OkMapsFixture(_ s: ProviderContractSubject,
                                file: StaticString = #filePath, line: UInt = #line) async throws {
        let snap = try await s.make(.valid, SpyHTTPClient(data: try fixture(s), statusCode: 200)).fetch().snapshot
        XCTAssertEqual(snap.status, .ok, file: file, line: line)
        XCTAssertEqual(snap.limits.count, s.expectedLimitCount, file: file, line: line)
        for limit in snap.limits {
            XCTAssertEqual(limit.severity,
                           Severity.from(percent: limit.percentUsed, warning: warning, critical: critical),
                           limit.id, file: file, line: line)
            XCTAssertFalse(limit.id.isEmpty, file: file, line: line)
            XCTAssertFalse(limit.label.isEmpty, file: file, line: line)
        }
    }

    /// C5: credential not found ⇒ .needsSignIn.
    static func c5NotFoundNeedsSignIn(_ s: ProviderContractSubject,
                                      file: StaticString = #filePath, line: UInt = #line) async throws {
        let snap = try await s.make(.notFound, SpyHTTPClient()).fetch().snapshot
        XCTAssertEqual(snap.status, .needsSignIn, file: file, line: line)
    }

    /// C6: expired credential ⇒ .stale with a sign-in fix and zero HTTP calls.
    static func c6ExpiredIsStaleWithoutNetwork(_ s: ProviderContractSubject,
                                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let spy = SpyHTTPClient()
        let snap = try await s.make(.expired, spy).fetch().snapshot
        guard case .stale(_, .signIn) = snap.status else {
            return XCTFail("expected .stale with a sign-in fix, got \(snap.status)", file: file, line: line)
        }
        XCTAssertTrue(spy.calls.isEmpty, file: file, line: line)
    }

    /// C7: HTTP outcome → status class.
    static func c7HTTPStatusMapping(_ s: ProviderContractSubject,
                                    file: StaticString = #filePath, line: UInt = #line) async throws {
        func isStale(_ st: FetchStatus) -> Bool { if case .stale = st { return true }; return false }
        func isError(_ st: FetchStatus) -> Bool { if case .error = st { return true }; return false }
        func isRateLimited(_ st: FetchStatus) -> Bool { if case .rateLimited = st { return true }; return false }

        let status401 = try await s.make(.valid, SpyHTTPClient(statusCode: 401)).fetch().snapshot.status
        XCTAssertTrue(isStale(status401), "401", file: file, line: line)
        XCTAssertTrue(status401.offersSignIn, "401", file: file, line: line)
        let status429 = try await s.make(.valid, SpyHTTPClient(statusCode: 429)).fetch().snapshot.status
        XCTAssertTrue(isRateLimited(status429), "429", file: file, line: line)
        let status500 = try await s.make(.valid, SpyHTTPClient(statusCode: 500)).fetch().snapshot.status
        XCTAssertTrue(isError(status500), "500", file: file, line: line)
        let statusURLError = try await s.make(.valid, ThrowingHTTPClient(error: URLError(.notConnectedToInternet))).fetch().snapshot.status
        XCTAssertTrue(isStale(statusURLError), "URLError", file: file, line: line)
        let statusBadJSON = try await s.make(.valid, SpyHTTPClient(data: "{".data(using: .utf8)!, statusCode: 200)).fetch().snapshot.status
        XCTAssertTrue(isError(statusBadJSON), "bad JSON", file: file, line: line)
    }

    /// C8: exactly one GET carrying the bearer token.
    static func c8SendsBearerOnce(_ s: ProviderContractSubject,
                                  file: StaticString = #filePath, line: UInt = #line) async throws {
        let spy = SpyHTTPClient(data: try fixture(s), statusCode: 200)
        _ = try await s.make(.valid, spy).fetch().snapshot
        XCTAssertEqual(spy.calls.count, 1, file: file, line: line)
        XCTAssertEqual(spy.calls.first?.headers["Authorization"], "Bearer \(token)", file: file, line: line)
    }

    /// C9: fetchedAt is "now".
    static func c9FetchedAtIsNow(_ s: ProviderContractSubject,
                                 file: StaticString = #filePath, line: UInt = #line) async throws {
        let before = Date()
        let snap = try await s.make(.valid, SpyHTTPClient(data: try fixture(s), statusCode: 200)).fetch().snapshot
        let after = Date()
        XCTAssertGreaterThanOrEqual(snap.fetchedAt, before, file: file, line: line)
        XCTAssertLessThanOrEqual(snap.fetchedAt, after, file: file, line: line)
    }

    /// C10: minimumInterval is never negative.
    static func c10MinimumIntervalNonNegative(_ s: ProviderContractSubject,
                                              file: StaticString = #filePath, line: UInt = #line) {
        let p = s.make(.valid, SpyHTTPClient())
        XCTAssertGreaterThanOrEqual(p.minimumInterval, 0, file: file, line: line)
    }

    /// C11: requestSent is true exactly when an HTTP request went out.
    static func c11RequestSentMatchesTheNetwork(_ s: ProviderContractSubject,
                                                file: StaticString = #filePath, line: UInt = #line) async throws {
        let bodies: [(Data, Int)] = [(try fixture(s), 200), (Data(), 401), (Data(), 403), (Data(), 429), (Data(), 500)]
        for credential in CredentialOutcome.allCases {
            for (data, status) in bodies {
                let spy = SpyHTTPClient(data: data, statusCode: status)
                let outcome = try await s.make(credential, spy).fetch()
                XCTAssertEqual(outcome.requestSent, !spy.calls.isEmpty, "\(credential) \(status)", file: file, line: line)
            }
        }
    }
}
