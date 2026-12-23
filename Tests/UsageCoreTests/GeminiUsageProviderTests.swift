import XCTest
import Foundation
@testable import UsageCore

final class GeminiUsageProviderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_767_600_000)
    private let renew = FetchStatus.stale(reason: "Open Gemini CLI to renew its sign-in", fix: .signIn)

    private func auth(expiresIn seconds: TimeInterval? = 3600, account: String = "acct-fingerprint") -> GeminiAuth {
        GeminiAuth(accessToken: "SECRET-MARKER-1",
                   expiresAt: seconds.map { now.addingTimeInterval($0) },
                   accountFingerprint: account)
    }

    private func provider(_ result: Result<GeminiAuth, Error>,
                          client: UsageHTTPClient,
                          projectID: String? = nil) -> GeminiUsageProvider {
        GeminiUsageProvider(authReader: StubGeminiAuthReader(result: result),
                            httpClient: client,
                            projectID: projectID,
                            now: { [now] in now })
    }

    private func quota() throws -> Data { try Fixtures.data("gemini_quota_response") }

    func testFetchesQuotaEndpointWithExpectedHeadersAndEmptyBody() async throws {
        let spy = SpyHTTPClient(data: try quota())
        let outcome = try await provider(.success(auth()), client: spy).fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertEqual(outcome.snapshot.provider, .gemini)
        XCTAssertEqual(outcome.snapshot.fetchedAt, now)
        XCTAssertEqual(outcome.snapshot.limits.map(\.id), ["daily_pro", "daily_flash", "daily_flash_lite"])
        XCTAssertEqual(outcome.snapshot.limits.first?.percentUsed ?? 0, 28, accuracy: 0.001)
        XCTAssertTrue(outcome.requestSent)
        XCTAssertEqual(outcome.credentialFingerprint, "acct-fingerprint")
        XCTAssertEqual(spy.calls.count, 1)
        XCTAssertEqual(spy.calls[0].method, "POST")
        XCTAssertEqual(spy.calls[0].url, GeminiHTTPClient.quotaURL)
        XCTAssertEqual(spy.calls[0].headers, [
            "Authorization": "Bearer SECRET-MARKER-1",
            "Content-Type": "application/json",
            "Accept": "application/json"
        ])
        XCTAssertEqual(spy.calls[0].body, Data("{}".utf8))
    }

    func testSendsConfiguredProjectIDInQuotaBody() async throws {
        let spy = SpyHTTPClient(data: try quota())
        let outcome = try await provider(.success(auth()), client: spy, projectID: "my-gcp-project-1").fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertEqual(spy.calls.count, 1)
        let body = try XCTUnwrap(spy.calls[0].body)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(json, ["project": "my-gcp-project-1"])
    }

    func testNumericOrUnsafeProjectIDIsIgnored() {
        XCTAssertNil(GeminiUsageProvider.validProjectID("1234567890"))
        XCTAssertNil(GeminiUsageProvider.validProjectID(""))
        XCTAssertNil(GeminiUsageProvider.validProjectID("bad\nproject"))
        XCTAssertNil(GeminiUsageProvider.validProjectID("bad\"project"))
        XCTAssertEqual(GeminiUsageProvider.validProjectID("my-project-123"), "my-project-123")
        XCTAssertEqual(GeminiUsageProvider.defaultProjectID(environment: ["GOOGLE_CLOUD_PROJECT": "proj-a"]), "proj-a")
        XCTAssertEqual(GeminiUsageProvider.defaultProjectID(environment: ["GOOGLE_CLOUD_PROJECT_ID": "proj-b"]), "proj-b")
    }

    func testDiscoversProjectViaLoadCodeAssistWhenEmptyQuotaReturnedAndCachesIt() async throws {
        let quotaData = try quota()
        let client = RoutingHTTPClient { call in
            if call.url == GeminiHTTPClient.loadCodeAssistURL {
                return (Data(#"{"cloudaicompanionProject":"managed-proj-1"}"#.utf8), 200, [:])
            }
            if let body = call.body,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: String],
               json["project"] == "managed-proj-1" {
                return (quotaData, 200, [:])
            }
            return (Data("{}".utf8), 200, [:])
        }
        let gemini = provider(.success(auth()), client: client)

        let first = try await gemini.fetch()
        XCTAssertEqual(first.snapshot.status, .ok)
        XCTAssertEqual(first.snapshot.limits.count, 3)
        XCTAssertEqual(client.calls.map(\.url), [
            GeminiHTTPClient.quotaURL,
            GeminiHTTPClient.loadCodeAssistURL,
            GeminiHTTPClient.quotaURL
        ])

        let second = try await gemini.fetch()
        XCTAssertEqual(second.snapshot.status, .ok)
        XCTAssertEqual(client.calls.count, 4)
        XCTAssertEqual(client.calls.last?.url, GeminiHTTPClient.quotaURL)
    }

    func testDiscoversProjectWhenFirstQuotaCallReturns400() async throws {
        let quotaData = try quota()
        let client = RoutingHTTPClient { call in
            if call.url == GeminiHTTPClient.loadCodeAssistURL {
                return (Data(#"{"cloudaicompanionProject":"managed-proj-2"}"#.utf8), 200, [:])
            }
            if let body = call.body,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: String],
               json["project"] == "managed-proj-2" {
                return (quotaData, 200, [:])
            }
            return (Data(), 400, [:])
        }
        let outcome = try await provider(.success(auth()), client: client).fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertEqual(outcome.snapshot.limits.count, 3)
    }

    func testMissingSignInNeedsSignInWithoutARequest() async throws {
        let spy = SpyHTTPClient()
        let outcome = try await provider(.failure(GeminiAuthError.notFound), client: spy).fetch()
        XCTAssertEqual(outcome.snapshot.status, .needsSignIn)
        XCTAssertFalse(outcome.requestSent)
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testUnsupportedAuthTypeReportsClearErrorWithoutARequest() async throws {
        let spy = SpyHTTPClient()
        let outcome = try await provider(.failure(GeminiAuthError.unsupportedAuthType), client: spy).fetch()
        XCTAssertEqual(outcome.snapshot.status, .error(message: "Gemini requires Google sign-in"))
        XCTAssertFalse(outcome.requestSent)
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testUnreadableSignInIsAnErrorWithoutARequest() async throws {
        for error in [GeminiAuthError.unreadable, .malformed] {
            let spy = SpyHTTPClient()
            let outcome = try await provider(.failure(error), client: spy).fetch()
            XCTAssertEqual(outcome.snapshot.status, .error(message: "Can't read Gemini sign-in"), "\(error)")
            XCTAssertFalse(outcome.requestSent)
            XCTAssertTrue(spy.calls.isEmpty)
        }
    }

    func testExpiredTokenIsStaleWithoutARequest() async throws {
        let spy = SpyHTTPClient(data: try quota())
        let outcome = try await provider(.success(auth(expiresIn: -1)), client: spy).fetch()
        XCTAssertEqual(outcome.snapshot.status, renew)
        XCTAssertFalse(outcome.requestSent)
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testTokenInsideSafetyMarginIsTreatedAsExpired() async throws {
        let spy = SpyHTTPClient(data: try quota())
        let outcome = try await provider(.success(auth(expiresIn: 60)), client: spy).fetch()
        XCTAssertEqual(outcome.snapshot.status, renew)
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testTokenJustOutsideSafetyMarginIsSent() async throws {
        let spy = SpyHTTPClient(data: try quota())
        let outcome = try await provider(.success(auth(expiresIn: 61)), client: spy).fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertEqual(spy.calls.count, 1)
    }

    func testEmptyBucketsWithNoProjectIsAnError() async throws {
        let outcome = try await provider(.success(auth()), client: SpyHTTPClient(data: Data("{}".utf8))).fetch()
        XCTAssertEqual(outcome.snapshot.status, .error(message: "Gemini returned no usage"))
    }

    func testUnauthorizedNeedsRenewalAndCountsAsARequest() async throws {
        let outcome = try await provider(.success(auth()), client: SpyHTTPClient(statusCode: 401)).fetch()
        XCTAssertEqual(outcome.snapshot.status, renew)
        XCTAssertTrue(outcome.requestSent)
        XCTAssertEqual(outcome.credentialFingerprint, "acct-fingerprint")
    }

    func testForbiddenIsDeniedNotExpired() async throws {
        let outcome = try await provider(.success(auth()), client: SpyHTTPClient(statusCode: 403)).fetch()
        XCTAssertEqual(outcome.snapshot.status, .error(message: "Gemini denied access"))
        XCTAssertEqual(outcome.failure, .http(403))
    }

    func testRateLimitedHonorsRetryAfterSeconds() async throws {
        let client = SpyHTTPClient(statusCode: 429, responseHeaders: ["Retry-After": "850"])
        let outcome = try await provider(.success(auth()), client: client).fetch()
        XCTAssertEqual(outcome.snapshot.status, .rateLimited(until: now.addingTimeInterval(850), wait: 850))
        XCTAssertEqual(outcome.credentialFingerprint, "acct-fingerprint")
    }

    func testOtherStatusIsAnError() async throws {
        let outcome = try await provider(.success(auth()), client: SpyHTTPClient(statusCode: 500)).fetch()
        XCTAssertEqual(outcome.snapshot.status, .error(message: "HTTP 500"))
    }

    func testBadJSONIsAnError() async throws {
        let outcome = try await provider(.success(auth()), client: SpyHTTPClient(data: Data("{".utf8))).fetch()
        XCTAssertEqual(outcome.snapshot.status, .error(message: "Couldn't read usage data"))
    }

    func testOfflineErrorIsStaleWithoutASentRequest() async throws {
        let outcome = try await provider(.success(auth()),
                                         client: ThrowingHTTPClient(error: URLError(.notConnectedToInternet))).fetch()
        XCTAssertEqual(outcome.snapshot.status, .stale(reason: "Network unavailable — retrying"))
        XCTAssertFalse(outcome.requestSent)
    }

    func testOversizedResponseIsAnError() async throws {
        let outcome = try await provider(.success(auth()),
                                         client: ThrowingHTTPClient(error: GeminiHTTPClientError.responseTooLarge)).fetch()
        XCTAssertEqual(outcome.snapshot.status, .error(message: "Unexpected error"))
    }

    func testFingerprintIsTheAccount() {
        XCTAssertEqual(provider(.success(auth()), client: SpyHTTPClient()).credentialFingerprint(), "acct-fingerprint")
        XCTAssertNil(provider(.failure(GeminiAuthError.notFound), client: SpyHTTPClient()).credentialFingerprint())
    }

    func testIntervalsHoldFiveMinutesForEveryRefresh() {
        let gemini = provider(.success(auth()), client: SpyHTTPClient())
        XCTAssertEqual(gemini.id, .gemini)
        XCTAssertEqual(gemini.minimumInterval, 270)
        XCTAssertEqual(gemini.manualMinimumInterval, 270)
        XCTAssertNil(gemini.fastMinimumInterval)
    }

    func testAccessDeniedMapsToKeychainDeniedWithoutARequest() async throws {
        let spy = SpyHTTPClient()
        let outcome = try await provider(.failure(GeminiAuthError.accessDenied), client: spy).fetch()
        XCTAssertEqual(outcome.snapshot.status, .keychainDenied)
        XCTAssertFalse(outcome.requestSent)
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testAntigravityDiscoversProjectAndFetchesQuotaSummaryAndCachesProject() async throws {
        let summaryData = try Fixtures.data("antigravity_quota_summary")
        let client = RoutingHTTPClient { call in
            if call.url == GeminiHTTPClient.antigravityLoadCodeAssistURL {
                return (Data(#"{"cloudaicompanionProject":"agy-proj-1"}"#.utf8), 200, [:])
            }
            if call.url == GeminiHTTPClient.antigravityQuotaSummaryURL {
                return (summaryData, 200, [:])
            }
            return (Data(), 404, [:])
        }
        let agyAuth = GeminiAuth(accessToken: "SECRET-MARKER-AGY",
                                 expiresAt: now.addingTimeInterval(3600),
                                 accountFingerprint: "agy-acct",
                                 source: .antigravity)
        let gemini = provider(.success(agyAuth), client: client)

        let first = try await gemini.fetch()
        XCTAssertEqual(first.snapshot.status, .ok)
        XCTAssertEqual(first.snapshot.limits.map(\.id), ["session", "weekly_all", "weekly_scoped#Claude & GPT"])
        XCTAssertEqual(first.snapshot.limits[0].percentUsed, 2, accuracy: 0.001)
        XCTAssertEqual(first.snapshot.limits[1].percentUsed, 98, accuracy: 0.001)
        XCTAssertEqual(first.credentialFingerprint, "agy-acct")
        XCTAssertEqual(client.calls.map(\.url), [
            GeminiHTTPClient.antigravityLoadCodeAssistURL,
            GeminiHTTPClient.antigravityQuotaSummaryURL
        ])
        XCTAssertEqual(client.calls[0].headers["User-Agent"], GeminiUsageProvider.antigravityUserAgent)
        XCTAssertEqual(client.calls[1].headers["User-Agent"], GeminiUsageProvider.antigravityUserAgent)
        XCTAssertEqual(client.calls[0].headers["X-Aicode-Account-Track"], "consumer")
        XCTAssertEqual(client.calls[1].headers["X-Aicode-Account-Track"], "consumer")

        let second = try await gemini.fetch()
        XCTAssertEqual(second.snapshot.status, .ok)
        XCTAssertEqual(client.calls.count, 3)
        XCTAssertEqual(client.calls.last?.url, GeminiHTTPClient.antigravityQuotaSummaryURL)
    }

    func testAntigravityFallsBackToDailyPerModelQuotaWhenSummaryOmitsGeminiGroup() async throws {
        let nonGemini = Data(#"{"groups":[{"displayName":"Claude and GPT models","buckets":[{"bucketId":"3p-weekly","window":"weekly","remainingFraction":0.0,"resetTime":"2026-12-10T04:06:00Z"}]}]}"#.utf8)
        let perModel = Data(#"{"buckets":[{"modelId":"gemini-4-pro","remainingFraction":0.03,"resetTime":"2026-12-13T01:59:00Z"},{"modelId":"claude-opus-5-5","remainingFraction":0.0,"resetTime":"2026-12-10T04:06:00Z"}]}"#.utf8)
        let client = RoutingHTTPClient { call in
            if call.url == GeminiHTTPClient.antigravityQuotaSummaryURL {
                return (nonGemini, 200, [:])
            }
            if call.url == GeminiHTTPClient.antigravityQuotaURL {
                return (perModel, 200, [:])
            }
            return (Data(), 404, [:])
        }
        let agyAuth = GeminiAuth(accessToken: "SECRET-MARKER-AGY",
                                 expiresAt: now.addingTimeInterval(3600),
                                 accountFingerprint: "agy-acct",
                                 source: .antigravity)
        let outcome = try await provider(.success(agyAuth), client: client, projectID: "agy-proj-1").fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertEqual(outcome.snapshot.limits.map(\.id), ["weekly_all", "weekly_scoped#Claude & GPT"])
        XCTAssertEqual(outcome.snapshot.headlineLimit?.id, "weekly_all")
        XCTAssertEqual(outcome.snapshot.headlineLimit?.displayPercent, 97)
        XCTAssertEqual(client.calls.map(\.url), [
            GeminiHTTPClient.antigravityQuotaSummaryURL,
            GeminiHTTPClient.antigravityQuotaURL
        ])
    }

    func testAntigravityFallsBackToPerModelWhenSummaryOnlyContainsArgonAndDeduplicates() async throws {
        let argonOnly = Data(#"{"groups":[{"displayName":"Gemini 4 Argon","buckets":[{"bucketId":"gemini-argon-weekly","window":"weekly","remainingFraction":0.0,"resetTime":"2026-12-12T00:00:00Z"}]},{"displayName":"Claude and GPT models","buckets":[{"bucketId":"3p-weekly","window":"weekly","remainingFraction":0.0,"resetTime":"2026-12-10T04:06:00Z"}]}]}"#.utf8)
        let perModel = Data(#"{"buckets":[{"modelId":"gemini-4-pro","remainingFraction":0.25,"resetTime":"2026-12-13T01:59:00Z"},{"modelId":"gemini-4-argon-high","remainingFraction":0.0,"resetTime":"2026-12-12T00:00:00Z"}]}"#.utf8)
        let client = RoutingHTTPClient { call in
            if call.url == GeminiHTTPClient.antigravityQuotaSummaryURL {
                return (argonOnly, 200, [:])
            }
            if call.url == GeminiHTTPClient.antigravityQuotaURL {
                return (perModel, 200, [:])
            }
            return (Data(), 404, [:])
        }
        let agyAuth = GeminiAuth(accessToken: "SECRET-MARKER-AGY",
                                 expiresAt: now.addingTimeInterval(3600),
                                 accountFingerprint: "agy-acct",
                                 source: .antigravity)
        let outcome = try await provider(.success(agyAuth), client: client, projectID: "agy-proj-1").fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertEqual(outcome.snapshot.limits.map(\.id),
                       ["weekly_all", "weekly_scoped#Gemini 4 Argon", "weekly_scoped#Claude & GPT"])
        XCTAssertEqual(outcome.snapshot.headlineLimit?.id, "weekly_all")
        XCTAssertEqual(outcome.snapshot.headlineLimit?.displayPercent, 75)
        XCTAssertEqual(client.calls.map(\.url), [
            GeminiHTTPClient.antigravityQuotaSummaryURL,
            GeminiHTTPClient.antigravityQuotaURL
        ])
    }

    func testAntigravityExpiredTokenSuggestsOpeningAgy() async throws {
        let spy = SpyHTTPClient()
        let agyAuth = GeminiAuth(accessToken: "SECRET-MARKER-AGY",
                                 expiresAt: now.addingTimeInterval(-10),
                                 accountFingerprint: "agy-acct",
                                 source: .antigravity)
        let outcome = try await provider(.success(agyAuth), client: spy).fetch()
        XCTAssertEqual(outcome.snapshot.status, .stale(reason: "Open agy to renew its sign-in", fix: .signIn))
        XCTAssertFalse(outcome.requestSent)
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testAntigravitySendsBusinessAccountTrackWhenConfigured() async throws {
        let summaryData = try Fixtures.data("antigravity_quota_summary")
        let client = RoutingHTTPClient { call in
            if call.url == GeminiHTTPClient.antigravityQuotaSummaryURL {
                return (summaryData, 200, [:])
            }
            return (Data(), 404, [:])
        }
        let agyAuth = GeminiAuth(accessToken: "SECRET-MARKER-AGY",
                                 expiresAt: now.addingTimeInterval(3600),
                                 accountFingerprint: "agy-acct",
                                 source: .antigravity,
                                 accountTrack: "business")
        let outcome = try await provider(.success(agyAuth), client: client, projectID: "agy-proj-1").fetch()
        XCTAssertEqual(outcome.snapshot.status, .ok)
        XCTAssertEqual(client.calls[0].headers["X-Aicode-Account-Track"], "business")
        XCTAssertEqual(client.calls[0].headers["User-Agent"], GeminiUsageProvider.antigravityUserAgent)
    }

    func testUnknownAccountFingerprintDoesNotCacheProjectID() async throws {
        let quotaData = try quota()
        let client = RoutingHTTPClient { call in
            if call.url == GeminiHTTPClient.loadCodeAssistURL {
                return (Data(#"{"cloudaicompanionProject":"managed-proj-anon"}"#.utf8), 200, [:])
            }
            if let body = call.body,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: String],
               json["project"] == "managed-proj-anon" {
                return (quotaData, 200, [:])
            }
            return (Data("{}".utf8), 200, [:])
        }
        let anonAuth = GeminiAuth(accessToken: "SECRET-MARKER-1",
                                  expiresAt: now.addingTimeInterval(3600),
                                  accountFingerprint: nil)
        let gemini = provider(.success(anonAuth), client: client)

        _ = try await gemini.fetch()
        _ = try await gemini.fetch()
        let discoveries = client.calls.filter { $0.url == GeminiHTTPClient.loadCodeAssistURL }
        XCTAssertEqual(discoveries.count, 2)
    }

    func testAccountDisplayNameReusesAuthReadDuringFetchWithoutReReadingStore() async throws {
        final class CountingReader: GeminiAuthReader, @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            let auth: GeminiAuth
            init(auth: GeminiAuth) { self.auth = auth }
            var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
            func readGeminiAuth() throws -> GeminiAuth {
                lock.lock(); count += 1; lock.unlock()
                return auth
            }
        }
        let reader = CountingReader(auth: GeminiAuth(accessToken: "SECRET-MARKER-1",
                                                     expiresAt: now.addingTimeInterval(3600),
                                                     accountFingerprint: "acct",
                                                     accountEmail: "dev@example.com"))
        let gemini = GeminiUsageProvider(authReader: reader, httpClient: SpyHTTPClient(data: try quota()),
                                         projectID: nil, now: { [now] in now })
        XCTAssertNil(gemini.accountDisplayName())
        XCTAssertEqual(reader.calls, 0)

        _ = try await gemini.fetch()
        XCTAssertEqual(reader.calls, 1)
        XCTAssertEqual(gemini.accountDisplayName(), "dev@example.com")
        XCTAssertEqual(reader.calls, 1)

        gemini.clearAccountDisplayName()
        XCTAssertNil(gemini.accountDisplayName())
    }
}
