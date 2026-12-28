import Foundation

/// Lets Claude Code renew its own OAuth token with one small headless reply, so gas never writes the Keychain.
public struct ClaudeCodeRenewer: TokenRenewer {
    public typealias Runner = @Sendable (_ executable: URL, _ arguments: [String]) async -> Int32?

    public static let arguments = [
        "-p", "Reply with OK",
        "--model", "haiku",
        "--tools", "",
        "--no-session-persistence",
        "--strict-mcp-config",
        "--disable-slash-commands"
    ]
    #if os(Windows)
    /// Foundation on Windows drops empty arguments, so the empty tool list goes in the `=` form.
    public static let windowsArguments = arguments.map { $0 == "--tools" ? "--tools=" : $0 }.filter { !$0.isEmpty }
    #endif
    /// An API key in Claude Code's settings would let the call succeed without a token renewal; this caps the spend.
    public static let minimumGap: TimeInterval = 60 * 60
    private let enabled: @Sendable () -> Bool
    private let locate: @Sendable () async -> URL?
    private let run: Runner
    private let now: @Sendable () -> Date
    private let attempts = RenewAttemptLog()

    public init(isEnabled: @escaping @Sendable () -> Bool = { true },
                locate: @escaping @Sendable () async -> URL? = { await CLITool.claude.locate() },
                run: @escaping Runner = ClaudeCodeRenewer.runProcess,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.enabled = isEnabled
        self.locate = locate
        self.run = run
        self.now = now
    }

    public var isEnabled: Bool { enabled() }

    public func renew() async -> RenewResult {
        let date = now()
        if let recent = attempts.begin(at: date, gap: Self.minimumGap) {
            UsageLog.note("claude renew skipped: last try less than 1 h ago")
            return recent
        }
        let result: RenewResult
        if let claude = await locate() {
            #if os(Windows)
            let status = await run(claude, Self.windowsArguments)
            #else
            let status = await run(claude, Self.arguments)
            #endif
            UsageLog.note("claude renew exit=\(status.map(String.init) ?? "timeout")")
            result = status.map { $0 == 0 ? .renewed : .failed } ?? .unavailable
        } else {
            UsageLog.note("claude renew failed: claude not found")
            result = .unavailable
        }
        attempts.finish(result)
        return result
    }

    public static let runProcess: Runner = { executable, arguments in
        await ProcessRunner.run(executable: executable, arguments: arguments, timeout: 90).exitCode
    }
}
