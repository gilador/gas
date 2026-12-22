import Foundation

public final class ResetAttemptStore: @unchecked Sendable {
    private struct Attempt: Codable {
        let key: UUID
        let available: Int
    }

    private let lock = NSLock()
    private let fileURL: URL?
    private var pending: [String: Attempt]

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        let data = fileURL.flatMap { try? Data(contentsOf: $0) }
        pending = data.flatMap { try? JSONDecoder().decode([String: Attempt].self, from: $0) } ?? [:]
    }

    /// The key of the pending attempt, or a new one; nil when a new key could not be saved.
    public func begin(_ provider: ProviderID, available: Int) -> UUID? {
        lock.lock(); defer { lock.unlock() }
        if let saved = pending[provider.rawValue] { return saved.key }
        let attempt = Attempt(key: UUID(), available: available)
        pending[provider.rawValue] = attempt
        do {
            try save()
        } catch {
            pending[provider.rawValue] = nil
            return nil
        }
        return attempt.key
    }

    public func pendingAvailable(_ provider: ProviderID) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return pending[provider.rawValue]?.available
    }

    public func finish(_ provider: ProviderID) {
        lock.lock(); defer { lock.unlock() }
        guard pending.removeValue(forKey: provider.rawValue) != nil else { return }
        try? save()
    }

    private func save() throws {
        guard let fileURL else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(pending).write(to: fileURL, options: .atomic)
    }
}
