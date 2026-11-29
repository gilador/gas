import Foundation

public enum SignInResult: Equatable {
    case signedIn
    case timedOut
    case cancelled
}

@MainActor
public final class SignInWatcher {
    private let interval: TimeInterval
    private let timeout: TimeInterval
    private let now: () -> Date
    private let sleep: (TimeInterval) async -> Void
    private var running: [CLITool: (id: UUID, task: Task<SignInResult, Never>)] = [:]

    public init(interval: TimeInterval = 2, timeout: TimeInterval = 5 * 60,
                now: @escaping () -> Date = { Date() },
                sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) {
        self.interval = interval
        self.timeout = timeout
        self.now = now
        self.sleep = sleep
    }

    @discardableResult
    public func watch(_ tool: CLITool, isDone: @escaping () -> Bool, check: @escaping () async -> LoginStatus,
                      onSignedIn: @escaping () async -> Void) -> Task<SignInResult, Never> {
        running[tool]?.task.cancel()
        let id = UUID()
        let task = Task { @MainActor in
            let result = await self.poll(isDone: isDone, check: check)
            if result == .signedIn { await onSignedIn() }
            UsageLog.note("signin \(tool.rawValue) status=\(result)")
            if self.running[tool]?.id == id { self.running[tool] = nil }
            return result
        }
        running[tool] = (id, task)
        return task
    }

    private func poll(isDone: () -> Bool, check: () async -> LoginStatus) async -> SignInResult {
        let deadline = now().addingTimeInterval(timeout)
        guard !Task.isCancelled else { return .cancelled }
        // A CLI that already reports signed in must show a sign-out first, or the old sign-in would count.
        var signedOut = await check() != .loggedIn
        while now() < deadline {
            await sleep(interval)
            guard !Task.isCancelled else { return .cancelled }
            let status = await check()
            guard !Task.isCancelled else { return .cancelled }
            if status == .loggedOut { signedOut = true }
            if status == .loggedIn && signedOut { return .signedIn }
            if status != .loggedOut && isDone() { return .signedIn }
        }
        return .timedOut
    }
}
