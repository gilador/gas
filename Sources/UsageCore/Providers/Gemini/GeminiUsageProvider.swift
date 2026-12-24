import Foundation

public struct GeminiUsageProvider: UsageProvider {
    public let id: ProviderID = .gemini
    public let manualMinimumInterval: TimeInterval = 5 * 60 - 30
    public let fastMinimumInterval: TimeInterval? = nil

    static let renewReason = "Open Gemini CLI to renew its sign-in"
    static let antigravityRenewReason = "Open agy to renew its sign-in"
    static let expiryMargin: TimeInterval = GeminiAuth.expiryMargin

    static let antigravityClientVersion = "1.5.30"
    // daily-cloudcode-pa returns 403 for a plain gas UA and omits Gemini Models without a versioned prefix (see ADR 0027).
    static let antigravityUserAgent = "antigravity/cli/\(antigravityClientVersion) (gas)"

    private struct QuotaRequest: Encodable {
        let project: String?
    }

    private struct LoadCodeAssistRequest: Encodable {
        struct Metadata: Encodable {
            let ideType: String
            let platform: String?
            let pluginType: String

            init(ideType: String = "GEMINI_CLI", platform: String? = nil, pluginType: String = "GEMINI") {
                self.ideType = ideType
                self.platform = platform
                self.pluginType = pluginType
            }
        }
        let metadata: Metadata

        init(metadata: Metadata = Metadata()) {
            self.metadata = metadata
        }
    }

    private final class ProjectCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entry: (fingerprint: String, projectID: String)?

        func projectID(for fingerprint: String?) -> String? {
            guard let fingerprint else { return nil }
            lock.lock(); defer { lock.unlock() }
            guard let entry, entry.fingerprint == fingerprint else { return nil }
            return entry.projectID
        }

        func set(_ projectID: String?, for fingerprint: String?) {
            guard let fingerprint else { return }
            lock.lock(); defer { lock.unlock() }
            entry = projectID.map { (fingerprint, $0) }
        }
    }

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

    private let authReader: GeminiAuthReader
    private let httpClient: UsageHTTPClient
    private let configuredProjectID: String?
    private let projectCache = ProjectCache()
    private let accountNameCache = AccountNameCache()
    private let now: @Sendable () -> Date
    private let warningThreshold: Double
    private let criticalThreshold: Double

    public init(authReader: GeminiAuthReader,
                httpClient: UsageHTTPClient,
                projectID: String? = GeminiUsageProvider.defaultProjectID(),
                now: @escaping @Sendable () -> Date = { Date() },
                warningThreshold: Double = 80,
                criticalThreshold: Double = 95) {
        self.authReader = authReader
        self.httpClient = httpClient
        self.configuredProjectID = Self.validProjectID(projectID)
        self.now = now
        self.warningThreshold = warningThreshold
        self.criticalThreshold = criticalThreshold
    }

    public static func defaultProjectID(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        validProjectID(environment["GOOGLE_CLOUD_PROJECT"]) ?? validProjectID(environment["GOOGLE_CLOUD_PROJECT_ID"])
    }

    public func fetch() async throws -> FetchOutcome {
        let start = now()

        let auth: GeminiAuth
        do {
            auth = try authReader.readGeminiAuth()
            accountNameCache.set(auth.accountEmail)
        } catch GeminiAuthError.notFound {
            accountNameCache.set(nil)
            return notSent(start, .needsSignIn)
        } catch GeminiAuthError.accessDenied {
            accountNameCache.set(nil)
            return notSent(start, .keychainDenied)
        } catch GeminiAuthError.unsupportedAuthType {
            accountNameCache.set(nil)
            return notSent(start, .error(message: "Gemini requires Google sign-in"))
        } catch {
            accountNameCache.set(nil)
            return notSent(start, .error(message: "Can't read Gemini sign-in"))
        }

        let renew = auth.source == .antigravity ? Self.antigravityRenewReason : Self.renewReason
        if auth.isExpired(at: start, margin: Self.expiryMargin) {
            return notSent(start, .stale(reason: renew, fix: .signIn))
        }

        var headers = [
            "Authorization": "Bearer \(auth.accessToken)",
            "Content-Type": "application/json",
            "Accept": "application/json"
        ]
        if auth.source == .antigravity {
            let track = auth.accountTrack ?? "consumer"
            headers["User-Agent"] = Self.antigravityUserAgent
            headers["X-Aicode-Account-Track"] = track
        }

        let initialProject = configuredProjectID ?? projectCache.projectID(for: auth.accountFingerprint)
        let result: FetchOutcome
        switch auth.source {
        case .antigravity:
            result = await fetchAntigravityQuota(headers: headers, projectID: initialProject,
                                                 accountFingerprint: auth.accountFingerprint,
                                                 renewReason: renew, start: start)
        case .geminiCLI:
            result = await fetchQuota(headers: headers, projectID: initialProject,
                                      accountFingerprint: auth.accountFingerprint,
                                      renewReason: renew, start: start)
        }
        return FetchOutcome(snapshot: result.snapshot, requestSent: result.requestSent,
                            credentialFingerprint: auth.accountFingerprint, failure: result.failure)
    }

    public func credentialFingerprint() -> String? {
        (try? authReader.readGeminiAuth())?.accountFingerprint
    }

    public func prepareForManualRefresh() {
        authReader.resetKeychainDenial()
    }

    public func accountDisplayName() -> String? {
        accountNameCache.value
    }

    public func resolveAccountDisplayName() -> String? {
        if let cached = accountNameCache.value { return cached }
        let resolved = (try? authReader.readGeminiAuth())?.accountEmail
        accountNameCache.set(resolved)
        return resolved
    }

    public func clearAccountDisplayName() {
        accountNameCache.set(nil)
    }

    private enum QuotaCallResult {
        case done(FetchOutcome)
        case needsProject(fallback: FetchOutcome)
    }

    private enum ProjectDiscovery {
        case project(String)
        case none
        case stop(FetchOutcome)
    }

    private enum SummaryCallResult {
        case ok(limits: [UsageLimit], groups: [GeminiQuotaSummaryResponse.Group], hasGemini: Bool)
        case terminal(FetchOutcome)
        case fallback(FetchOutcome)
    }

    private func fetchAntigravityQuota(headers: [String: String], projectID: String?,
                                       accountFingerprint: String?, renewReason: String,
                                       start: Date) async -> FetchOutcome {
        var resolvedProject = projectID
        var anyRequestSent = false

        if resolvedProject == nil {
            switch await discoverProject(url: GeminiHTTPClient.antigravityLoadCodeAssistURL,
                                         headers: headers, ideType: "ANTIGRAVITY", platform: "PLATFORM_UNSPECIFIED",
                                         renewReason: renewReason, previousRequestSent: false, start: start) {
            case .project(let discovered):
                anyRequestSent = true
                resolvedProject = discovered
                projectCache.set(discovered, for: accountFingerprint)
            case .stop(let outcome):
                return outcome
            case .none:
                anyRequestSent = true
                switch await discoverProject(url: GeminiHTTPClient.loadCodeAssistURL,
                                             headers: headers, ideType: "ANTIGRAVITY", platform: "PLATFORM_UNSPECIFIED",
                                             renewReason: renewReason, previousRequestSent: true, start: start) {
                case .project(let discovered):
                    resolvedProject = discovered
                    projectCache.set(discovered, for: accountFingerprint)
                case .stop(let outcome):
                    return outcome
                case .none:
                    break
                }
            }
        }

        let primary = await requestSummary(url: GeminiHTTPClient.antigravityQuotaSummaryURL,
                                           headers: headers, projectID: resolvedProject,
                                           renewReason: renewReason, previousRequestSent: anyRequestSent, start: start)
        switch primary {
        case .ok(let limits, _, let hasGemini) where hasGemini:
            return FetchOutcome(snapshot: UsageSnapshot(provider: .gemini, fetchedAt: start,
                                                        limits: limits, status: .ok), requestSent: true)
        case .terminal(let outcome):
            clearCachedProjectIfNeeded(projectID: resolvedProject, failure: outcome.failure,
                                       accountFingerprint: accountFingerprint)
            return outcome
        case .ok(let primaryLimits, let primaryGroups, _):
            let perModel = await requestAntigravityPerModelQuota(headers: headers, projectID: resolvedProject,
                                                                 renewReason: renewReason, start: start)
            switch perModel {
            case .ok(let geminiLimits, _, _) where !geminiLimits.isEmpty:
                let merged = GeminiUsageMapper.mergePerModel(geminiLimits, withSummaryGroups: primaryGroups,
                                                             warning: warningThreshold, critical: criticalThreshold)
                return FetchOutcome(snapshot: UsageSnapshot(provider: .gemini, fetchedAt: start,
                                                            limits: merged, status: .ok),
                                    requestSent: true)
            case .terminal(let outcome):
                clearCachedProjectIfNeeded(projectID: resolvedProject, failure: outcome.failure,
                                           accountFingerprint: accountFingerprint)
                return outcome
            default:
                return FetchOutcome(snapshot: UsageSnapshot(provider: .gemini, fetchedAt: start,
                                                            limits: primaryLimits, status: .ok), requestSent: true)
            }
        case .fallback(let primaryFailure):
            let perModel = await requestAntigravityPerModelQuota(headers: headers, projectID: resolvedProject,
                                                                 renewReason: renewReason, start: start)
            switch perModel {
            case .ok(let limits, _, _) where !limits.isEmpty:
                return FetchOutcome(snapshot: UsageSnapshot(provider: .gemini, fetchedAt: start,
                                                            limits: limits, status: .ok), requestSent: true)
            case .terminal(let outcome):
                clearCachedProjectIfNeeded(projectID: resolvedProject, failure: outcome.failure,
                                           accountFingerprint: accountFingerprint)
                return outcome
            default:
                break
            }
            let secondary = await requestSummary(url: GeminiHTTPClient.antigravityQuotaSummaryFallbackURL,
                                                 headers: headers, projectID: resolvedProject,
                                                 renewReason: renewReason, previousRequestSent: true, start: start)
            switch secondary {
            case .ok(let limits, _, _):
                return FetchOutcome(snapshot: UsageSnapshot(provider: .gemini, fetchedAt: start,
                                                            limits: limits, status: .ok), requestSent: true)
            case .terminal(let outcome):
                clearCachedProjectIfNeeded(projectID: resolvedProject, failure: outcome.failure,
                                           accountFingerprint: accountFingerprint)
                return outcome
            case .fallback(let secondaryFailure):
                clearCachedProjectIfNeeded(projectID: resolvedProject, failure: secondaryFailure.failure ?? primaryFailure.failure,
                                           accountFingerprint: accountFingerprint)
                return primaryFailure
            }
        }
    }

    private func requestAntigravityPerModelQuota(headers: [String: String], projectID: String?,
                                                 renewReason: String, start: Date) async -> SummaryCallResult {
        do {
            let body = try JSONEncoder().encode(QuotaRequest(project: projectID))
            let (data, response) = try await httpClient.post(GeminiHTTPClient.antigravityQuotaURL,
                                                             headers: headers, body: body)
            UsageLog.response(.gemini, response, data: data)
            switch response.statusCode {
            case 401:
                return .terminal(outcome(start, .stale(reason: renewReason, fix: .signIn)))
            case 403:
                return .fallback(outcome(start, .error(message: "Gemini denied access"), failure: .http(403)))
            case 429:
                let retryAfter = RetryAfter.seconds(from: response, now: start)
                return .terminal(outcome(start, .rateLimited(until: start.addingTimeInterval(retryAfter), wait: retryAfter)))
            case 200..<300:
                break
            default:
                return .fallback(outcome(start, .error(message: "HTTP \(response.statusCode)"),
                                         failure: .http(response.statusCode)))
            }
            let decoded = try JSONDecoder().decode(GeminiQuotaResponse.self, from: data)
            let limits = GeminiUsageMapper.mapAntigravityPerModel(decoded.buckets, now: start,
                                                                  warning: warningThreshold, critical: criticalThreshold)
            guard !limits.isEmpty else {
                return .fallback(outcome(start, .error(message: "Gemini returned no usage")))
            }
            return .ok(limits: limits, groups: [], hasGemini: true)
        } catch let error as URLError {
            UsageLog.networkError(.gemini, error)
            return .terminal(outcome(start, .stale(reason: "Network unavailable — retrying"),
                                     requestSent: true, failure: .network))
        } catch {
            return .fallback(outcome(start, .error(message: "Couldn't read usage data")))
        }
    }

    private func requestSummary(url: URL, headers: [String: String], projectID: String?,
                                renewReason: String, previousRequestSent: Bool,
                                start: Date) async -> SummaryCallResult {
        do {
            let body = try JSONEncoder().encode(QuotaRequest(project: projectID))
            let (data, response) = try await httpClient.post(url, headers: headers, body: body)
            UsageLog.response(.gemini, response, data: data)
            switch response.statusCode {
            case 401:
                return .terminal(outcome(start, .stale(reason: renewReason, fix: .signIn)))
            case 403:
                return .fallback(outcome(start, .error(message: "Gemini denied access"), failure: .http(403)))
            case 429:
                let retryAfter = RetryAfter.seconds(from: response, now: start)
                return .terminal(outcome(start, .rateLimited(until: start.addingTimeInterval(retryAfter), wait: retryAfter)))
            case 200..<300:
                break
            default:
                return .fallback(outcome(start, .error(message: "HTTP \(response.statusCode)"),
                                         failure: .http(response.statusCode)))
            }
            let decoded = try JSONDecoder().decode(GeminiQuotaSummaryResponse.self, from: data)
            let groups = decoded.resolvedGroups
            let limits = GeminiUsageMapper.mapSummary(groups, warning: warningThreshold, critical: criticalThreshold)
            guard !limits.isEmpty else {
                return .fallback(outcome(start, .error(message: "Gemini returned no usage")))
            }
            return .ok(limits: limits, groups: groups, hasGemini: GeminiUsageMapper.hasGeminiGroup(groups))
        } catch let error as URLError {
            UsageLog.networkError(.gemini, error)
            let sent = previousRequestSent || error.code != .notConnectedToInternet
            return .terminal(outcome(start, .stale(reason: "Network unavailable — retrying"),
                                     requestSent: sent, failure: .network))
        } catch is DecodingError {
            return .fallback(outcome(start, .error(message: "Couldn't read usage data")))
        } catch {
            return .terminal(outcome(start, .error(message: "Unexpected error")))
        }
    }

    private func clearCachedProjectIfNeeded(projectID: String?, failure: FetchFailure?, accountFingerprint: String?) {
        if projectID != nil, configuredProjectID == nil,
           case .http(let code)? = failure, code == 400 || code == 403 {
            projectCache.set(nil, for: accountFingerprint)
        }
    }

    private func fetchQuota(headers: [String: String], projectID: String?,
                            accountFingerprint: String?, renewReason: String,
                            start: Date) async -> FetchOutcome {
        let first = await requestQuota(headers: headers, projectID: projectID,
                                       allowProjectFallback: projectID == nil,
                                       renewReason: renewReason, start: start)
        switch first {
        case .done(let outcome):
            clearCachedProjectIfNeeded(projectID: projectID, failure: outcome.failure,
                                       accountFingerprint: accountFingerprint)
            return outcome
        case .needsProject(let fallback):
            switch await discoverProject(url: GeminiHTTPClient.loadCodeAssistURL,
                                         headers: headers, ideType: "GEMINI_CLI", platform: nil,
                                         renewReason: renewReason, previousRequestSent: true, start: start) {
            case .project(let discovered):
                projectCache.set(discovered, for: accountFingerprint)
                switch await requestQuota(headers: headers, projectID: discovered,
                                          allowProjectFallback: false,
                                          renewReason: renewReason, start: start) {
                case .done(let outcome):
                    return outcome
                case .needsProject(let fallback):
                    return fallback
                }
            case .none:
                return fallback
            case .stop(let outcome):
                return outcome
            }
        }
    }

    private func requestQuota(headers: [String: String], projectID: String?,
                              allowProjectFallback: Bool, renewReason: String,
                              start: Date) async -> QuotaCallResult {
        do {
            let body = try JSONEncoder().encode(QuotaRequest(project: projectID))
            let (data, response) = try await httpClient.post(GeminiHTTPClient.quotaURL, headers: headers, body: body)
            UsageLog.response(.gemini, response, data: data)
            switch response.statusCode {
            case 401:
                return .done(outcome(start, .stale(reason: renewReason, fix: .signIn)))
            case 403:
                return .done(outcome(start, .error(message: "Gemini denied access"), failure: .http(403)))
            case 429:
                let retryAfter = RetryAfter.seconds(from: response, now: start)
                return .done(outcome(start, .rateLimited(until: start.addingTimeInterval(retryAfter), wait: retryAfter)))
            case 200..<300:
                break
            default:
                let failed = outcome(start, .error(message: "HTTP \(response.statusCode)"),
                                     failure: .http(response.statusCode))
                if allowProjectFallback, response.statusCode == 400 {
                    return .needsProject(fallback: failed)
                }
                return .done(failed)
            }
            let decoded = try JSONDecoder().decode(GeminiQuotaResponse.self, from: data)
            let limits = GeminiUsageMapper.map(decoded.buckets, warning: warningThreshold, critical: criticalThreshold)
            guard !limits.isEmpty else {
                let empty = outcome(start, .error(message: "Gemini returned no usage"))
                return allowProjectFallback ? .needsProject(fallback: empty) : .done(empty)
            }
            return .done(FetchOutcome(snapshot: UsageSnapshot(provider: .gemini, fetchedAt: start,
                                                              limits: limits, status: .ok), requestSent: true))
        } catch let error as URLError {
            UsageLog.networkError(.gemini, error)
            return .done(outcome(start, .stale(reason: "Network unavailable — retrying"),
                                 requestSent: error.code != .notConnectedToInternet, failure: .network))
        } catch is DecodingError {
            return .done(outcome(start, .error(message: "Couldn't read usage data")))
        } catch {
            return .done(outcome(start, .error(message: "Unexpected error")))
        }
    }

    private func discoverProject(url: URL, headers: [String: String], ideType: String, platform: String?,
                                 renewReason: String, previousRequestSent: Bool,
                                 start: Date) async -> ProjectDiscovery {
        do {
            let request = LoadCodeAssistRequest(metadata: .init(ideType: ideType, platform: platform, pluginType: "GEMINI"))
            let body = try JSONEncoder().encode(request)
            let (data, response) = try await httpClient.post(url, headers: headers, body: body)
            UsageLog.response(.gemini, response, data: data)
            switch response.statusCode {
            case 401:
                return .stop(outcome(start, .stale(reason: renewReason, fix: .signIn)))
            case 429:
                let retryAfter = RetryAfter.seconds(from: response, now: start)
                return .stop(outcome(start, .rateLimited(until: start.addingTimeInterval(retryAfter), wait: retryAfter)))
            case 200..<300:
                let decoded = try JSONDecoder().decode(GeminiLoadCodeAssistResponse.self, from: data)
                guard let project = Self.validProjectID(decoded.cloudaicompanionProject) else { return .none }
                return .project(project)
            default:
                return .none
            }
        } catch let error as URLError {
            UsageLog.networkError(.gemini, error)
            let sent = previousRequestSent || error.code != .notConnectedToInternet
            return .stop(outcome(start, .stale(reason: "Network unavailable — retrying"),
                                 requestSent: sent, failure: .network))
        } catch {
            return .none
        }
    }

    static func validProjectID(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...128).contains(raw.utf8.count),
              !raw.allSatisfy(\.isNumber),
              raw.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._:-".unicodeScalars.contains($0)) })
        else { return nil }
        return raw
    }

    private func notSent(_ start: Date, _ status: FetchStatus) -> FetchOutcome {
        outcome(start, status, requestSent: false)
    }

    private func outcome(_ start: Date, _ status: FetchStatus, requestSent: Bool = true,
                         failure: FetchFailure? = nil) -> FetchOutcome {
        FetchOutcome(snapshot: UsageSnapshot(provider: .gemini, fetchedAt: start, limits: [], status: status),
                     requestSent: requestSent, failure: failure)
    }
}
