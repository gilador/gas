import Foundation

/// The account whose new reset the user has not seen in the menu yet.
public struct ResetMark: Codable, Equatable, Sendable {
    public let account: String?

    public init(account: String?) { self.account = account }
}

/// What must survive a restart: the key of each account's undecided attempt, and the new mark. Accounts are tags, never raw ids.
public final class ResetAttemptStore: @unchecked Sendable {
    private struct Attempt: Codable {
        let key: UUID
        let available: Int
    }

    private struct Saved: Codable {
        var attempts: [String: Attempt] = [:]
        var new: [String: ResetMark] = [:]
    }

    private let lock = NSLock()
    private let fileURL: URL?
    private var saved: Saved

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        let data = fileURL.flatMap { try? Data(contentsOf: $0) }
        saved = data.flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    /// The key of the account's pending attempt, or a new one; nil when a new key could not be saved.
    public func begin(_ provider: ProviderID, account: String, available: Int) -> UUID? {
        lock.lock(); defer { lock.unlock() }
        let id = Self.id(provider, account)
        if let pending = saved.attempts[id] { return pending.key }
        let attempt = Attempt(key: UUID(), available: available)
        saved.attempts[id] = attempt
        do {
            try save()
        } catch {
            saved.attempts[id] = nil
            return nil
        }
        return attempt.key
    }

    public func pendingAvailable(_ provider: ProviderID, account: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return saved.attempts[Self.id(provider, account)]?.available
    }

    public func finish(_ provider: ProviderID, account: String) {
        lock.lock(); defer { lock.unlock() }
        guard saved.attempts.removeValue(forKey: Self.id(provider, account)) != nil else { return }
        try? save()
    }

    public func newMark(_ provider: ProviderID) -> ResetMark? {
        lock.lock(); defer { lock.unlock() }
        return saved.new[provider.rawValue]
    }

    public func markNew(_ provider: ProviderID, account: String?) {
        lock.lock(); defer { lock.unlock() }
        let mark = ResetMark(account: account)
        guard saved.new.updateValue(mark, forKey: provider.rawValue) != mark else { return }
        try? save()
    }

    public func clearNewMark(_ provider: ProviderID) {
        lock.lock(); defer { lock.unlock() }
        guard saved.new.removeValue(forKey: provider.rawValue) != nil else { return }
        try? save()
    }

    private static func id(_ provider: ProviderID, _ account: String) -> String { "\(provider.rawValue)#\(account)" }

    private func save() throws {
        guard let fileURL else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: fileURL, options: .atomic)
    }
}
