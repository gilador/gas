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

    private static let readPause: TimeInterval = 0.05

    private let lock = NSLock()
    private let fileURL: URL?
    private let read: @Sendable (URL) throws -> Data
    private let write: @Sendable (Data, URL) throws -> Void
    /// Nil until the file could be read; nothing is written before that.
    private var saved: Saved?

    /// `write` has to replace the file in one step.
    public init(fileURL: URL?, read: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) },
                write: @escaping @Sendable (Data, URL) throws -> Void = ResetAttemptStore.writeAtomically) {
        self.fileURL = fileURL
        self.read = read
        self.write = write
    }

    @Sendable
    public static func writeAtomically(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// The key of the account's pending attempt, or a new one; nil when the file can't be read or a new key can't be saved.
    public func begin(_ provider: ProviderID, account: String, available: Int) -> UUID? {
        claim(provider, account: account, available: available)?.key
    }

    /// `begin`, and whether the key is from an earlier attempt.
    func claim(_ provider: ProviderID, account: String, available: Int) -> (key: UUID, reused: Bool)? {
        lock.lock(); defer { lock.unlock() }
        guard var saved = load() else { return nil }
        let id = Self.id(provider, account)
        if let pending = saved.attempts[id] { return (pending.key, true) }
        let attempt = Attempt(key: UUID(), available: available)
        saved.attempts[id] = attempt
        do {
            try save(saved)
        } catch {
            return nil
        }
        self.saved = saved
        return (attempt.key, false)
    }

    public func pendingAvailable(_ provider: ProviderID, account: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return load()?.attempts[Self.id(provider, account)]?.available
    }

    public func finish(_ provider: ProviderID, account: String) {
        change { $0.attempts.removeValue(forKey: Self.id(provider, account)) != nil }
    }

    public func newMark(_ provider: ProviderID) -> ResetMark? {
        lock.lock(); defer { lock.unlock() }
        return load()?.new[provider.rawValue]
    }

    public func markNew(_ provider: ProviderID, account: String?) {
        let mark = ResetMark(account: account)
        change { $0.new.updateValue(mark, forKey: provider.rawValue) != mark }
    }

    public func clearNewMark(_ provider: ProviderID) {
        change { $0.new.removeValue(forKey: provider.rawValue) != nil }
    }

    private static func id(_ provider: ProviderID, _ account: String) -> String { "\(provider.rawValue)#\(account)" }

    /// Saves what `body` changed; it answers whether it changed anything.
    private func change(_ body: (inout Saved) -> Bool) {
        lock.lock(); defer { lock.unlock() }
        guard var changed = load(), body(&changed) else { return }
        saved = changed
        try? save(changed)
    }

    private func load() -> Saved? {
        if saved == nil { saved = (try? readFile()) ?? retriedRead() }
        return saved
    }

    private func retriedRead() -> Saved? {
        Thread.sleep(forTimeInterval: Self.readPause)
        return try? readFile()
    }

    private func readFile() throws -> Saved {
        guard let fileURL else { return Saved() }
        do {
            let data = try read(fileURL)
            return (try? JSONDecoder().decode(Saved.self, from: data)) ?? Saved()
        } catch CocoaError.fileReadNoSuchFile {
            return Saved()
        }
    }

    private func save(_ saved: Saved) throws {
        guard let fileURL else { return }
        try write(JSONEncoder().encode(saved), fileURL)
    }
}
