import Foundation

public struct ResetItem: Codable, Equatable, Sendable {
    public let kind: String?
    public let expiresAt: Date?

    public init(kind: String?, expiresAt: Date?) {
        self.kind = kind
        self.expiresAt = expiresAt
    }
}

public struct ResetSummary: Codable, Equatable, Sendable {
    public let available: Int
    public let items: [ResetItem]
    // Never in the saved board or a report: a stable account hash in a public report would link a user's reports.
    public let accountTag: String?

    enum CodingKeys: String, CodingKey { case available, items }

    public init(available: Int, items: [ResetItem], accountTag: String?) {
        self.available = available
        self.items = items
        self.accountTag = accountTag
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        available = try container.decode(Int.self, forKey: .available)
        items = try container.decode([ResetItem].self, forKey: .items)
        accountTag = nil
    }

    public var firstExpiry: Date? {
        let now = Date()
        return items.compactMap(\.expiresAt).filter { $0 > now }.min()
    }

    public static func accountTag(for accountID: String) -> String {
        Hashing.sha256(Data(accountID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

public enum ResetCountText {
    public static func text(for available: Int) -> String? {
        switch available {
        case ..<1: return nil
        case 1: return "1"
        default: return "1+"
        }
    }
}
