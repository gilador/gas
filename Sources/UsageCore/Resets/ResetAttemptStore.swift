import Foundation

public final class ResetAttemptStore: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL?
    private var pending: [String: String]

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        let data = fileURL.flatMap { try? Data(contentsOf: $0) }
        pending = data.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    public func begin(_ provider: ProviderID) -> UUID {
        lock.lock(); defer { lock.unlock() }
        if let saved = pending[provider.rawValue].flatMap(UUID.init(uuidString:)) { return saved }
        let key = UUID()
        pending[provider.rawValue] = key.uuidString
        save()
        return key
    }

    public func finish(_ provider: ProviderID) {
        lock.lock(); defer { lock.unlock() }
        guard pending.removeValue(forKey: provider.rawValue) != nil else { return }
        save()
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(pending) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
