import Foundation

public struct UsageSample: Codable, Sendable, Equatable {
    public let provider: ProviderID
    public let limitID: String
    public let percentUsed: Double
    public let resetsAt: Date?
    public let at: Date

    public init(provider: ProviderID, limitID: String, percentUsed: Double, resetsAt: Date?, at: Date) {
        self.provider = provider
        self.limitID = limitID
        self.percentUsed = percentUsed
        self.resetsAt = resetsAt
        self.at = at
    }
}
