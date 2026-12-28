import Foundation

/// Lets Codex renew its own sign-in by asking it for the limits, which spends no prompt, so gas never writes `auth.json`.
public struct CodexRenewer: TokenRenewer {
    public static let minimumGap: TimeInterval = 60 * 60
    /// Longer than the 45 seconds Codex gives its own renewal, which must not be cut off.
    public static let timeLimit: TimeInterval = 90

    private let enabled: @Sendable () -> Bool
    private let connect: @Sendable () async -> CodexResetClient?
    private let now: @Sendable () -> Date
    private let attempts = RenewAttemptLog()

    /// `connect` gives nil when Codex is not installed.
    public init(isEnabled: @escaping @Sendable () -> Bool = { true },
                connect: @escaping @Sendable () async -> CodexResetClient?,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.enabled = isEnabled
        self.connect = connect
        self.now = now
    }

    public var isEnabled: Bool { enabled() }

    /// Codex can answer after a refused renewal, so only a new expiry in `auth.json` proves that it worked.
    public func renew() async -> RenewResult {
        if let recent = attempts.begin(at: now(), gap: Self.minimumGap) {
            UsageLog.note("codex renew skipped: last try less than 1 h ago")
            return recent
        }
        let result: RenewResult
        if let client = await connect() {
            let answered = await client.renewSignIn(timeout: Self.timeLimit)
            UsageLog.note("codex renew answered=\(answered)")
            result = answered ? .renewed : .unavailable
        } else {
            UsageLog.note("codex renew failed: codex not found")
            result = .unavailable
        }
        attempts.finish(result)
        return result
    }
}
