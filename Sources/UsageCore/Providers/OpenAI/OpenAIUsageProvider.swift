import Foundation

public struct OpenAIUsageProvider: UsageProvider {
    public let id: ProviderID = .openai

    private final class AccountNameCache: @unchecked Sendable {
        private let lock = NSLock()
        private var name: String?

        var value: String? {
            lock.lock(); defer { lock.unlock() }
            return name
        }

        func set(_ next: String?) {
            lock.lock(); defer { lock.unlock() }
            name = next
        }
    }

    private let authReader: CodexAuthReader
    private let httpClient: UsageHTTPClient
    private let baseURL: URL
    private let warningThreshold: Double
    private let criticalThreshold: Double
    private let renewer: TokenRenewer?
    private let accountNameCache = AccountNameCache()

    public init(authReader: CodexAuthReader, httpClient: UsageHTTPClient, baseURL: URL,
                warningThreshold: Double = 80, criticalThreshold: Double = 95,
                renewer: TokenRenewer? = nil) {
        self.authReader = authReader
        self.httpClient = httpClient
        self.baseURL = baseURL
        self.warningThreshold = warningThreshold
        self.criticalThreshold = criticalThreshold
        self.renewer = renewer
    }

    public func fetch() async throws -> FetchOutcome {
        let now = Date()

        var auth: CodexAuth
        do {
            auth = try authReader.readCodexAuth()
            accountNameCache.set(auth.accountEmail)
        } catch TokenReaderError.notFound {
            accountNameCache.set(nil)
            return notSent(now, .needsSignIn)
        } catch {
            accountNameCache.set(nil)
            return notSent(now, .error(message: "Can't read Codex credentials"))
        }

        if let expiry = auth.expiresAt, expiry <= now {
            guard let renewer, renewer.isEnabled else {
                return notSent(now, .stale(reason: "Token expired — open Codex to refresh", fix: .signIn))
            }
            _ = await renewer.renew()
            guard let renewed = try? authReader.readCodexAuth(),
                  (renewed.expiresAt ?? .distantFuture) > Date() else {
                return notSent(now, .stale(reason: "Couldn't renew — sign in to Codex", fix: .signIn))
            }
            auth = renewed
            accountNameCache.set(auth.accountEmail)
        }

        let url = baseURL.appendingPathComponent("backend-api/wham/usage")
        var headers = [
            "Authorization": "Bearer \(auth.accessToken)",
            "Accept": "application/json"
        ]
        if let accountID = auth.accountID, !accountID.isEmpty {
            headers["ChatGPT-Account-Id"] = accountID
        }

        let result = await request(url, headers: headers, now: now)
        return FetchOutcome(snapshot: result.snapshot, requestSent: result.requestSent,
                            credentialFingerprint: Self.account(of: auth), failure: result.failure)
    }

    public func credentialFingerprint() -> String? {
        (try? authReader.readCodexAuth()).flatMap(Self.account(of:))
    }

    public func accountDisplayName() -> String? {
        accountNameCache.value
    }

    public func resolveAccountDisplayName() -> String? {
        if let cached = accountNameCache.value { return cached }
        let resolved = (try? authReader.readCodexAuth())?.accountEmail
        accountNameCache.set(resolved)
        return resolved
    }

    public func clearAccountDisplayName() {
        accountNameCache.set(nil)
    }

    private static func account(of auth: CodexAuth) -> String? {
        guard let accountID = auth.accountID, !accountID.isEmpty else { return nil }
        return accountID
    }

    private static func resets(in response: OpenAIUsageResponse) -> ResetSummary? {
        guard let count = response.resetCredits?.availableCount, count >= 0 else { return nil }
        let tag = response.accountID.flatMap { $0.isEmpty ? nil : ResetSummary.accountTag(for: $0) }
        return ResetSummary(available: count, items: [], accountTag: tag)
    }

    private func request(_ url: URL, headers: [String: String], now: Date) async -> FetchOutcome {
        do {
            let (data, response) = try await httpClient.get(url, headers: headers)
            UsageLog.response(.openai, response, data: data)
            if response.statusCode == 401 {
                return outcome(now, .stale(reason: "Unauthorized — open Codex to refresh", fix: .signIn))
            }
            if response.statusCode == 429 {
                let retryAfter = RetryAfter.seconds(from: response, now: now)
                return outcome(now, .rateLimited(until: now.addingTimeInterval(retryAfter), wait: retryAfter))
            }
            guard (200..<300).contains(response.statusCode) else {
                return outcome(now, .error(message: "HTTP \(response.statusCode)"), failure: .http(response.statusCode))
            }
            let decoded = try JSONDecoder().decode(OpenAIUsageResponse.self, from: data)
            let limits = OpenAIUsageMapper.map(decoded.rateLimit,
                                               warning: warningThreshold,
                                               critical: criticalThreshold)
            return FetchOutcome(snapshot: UsageSnapshot(provider: .openai, fetchedAt: now,
                                                        limits: limits, status: .ok,
                                                        resets: Self.resets(in: decoded)), requestSent: true)
        } catch let error as URLError {
            UsageLog.networkError(.openai, error)
            return outcome(now, .stale(reason: "Network unavailable — retrying"),
                           requestSent: error.code != .notConnectedToInternet, failure: .network)
        } catch is DecodingError {
            return outcome(now, .error(message: "Couldn't read usage data"))
        } catch {
            return outcome(now, .error(message: "Unexpected error"))
        }
    }

    private func notSent(_ now: Date, _ status: FetchStatus) -> FetchOutcome {
        outcome(now, status, requestSent: false)
    }

    private func outcome(_ now: Date, _ status: FetchStatus, requestSent: Bool = true,
                         failure: FetchFailure? = nil) -> FetchOutcome {
        FetchOutcome(snapshot: UsageSnapshot(provider: .openai, fetchedAt: now, limits: [], status: status),
                     requestSent: requestSent, failure: failure)
    }
}
