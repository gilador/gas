import Foundation

/// The one refresh counter of the app: the smallest age and the smallest countdown among the providers with numbers.
public struct RefreshCounter: Equatable, Sendable {
    public let updated: Date?
    public let next: Date?

    public init(rows: [UsageSnapshot], nextRefresh: (ProviderID) -> Date?) {
        let current = rows.filter { $0.status == .ok }
        // A row without numbers is stamped when it failed, which would read as fresh.
        let numbers = current.isEmpty ? rows.filter { !$0.limits.isEmpty } : current
        updated = numbers.map(\.fetchedAt).max()
        next = (numbers.isEmpty ? rows : numbers).compactMap { nextRefresh($0.provider) }.min()
    }

    public func ageText(now: Date) -> String? {
        updated.map { RelativeAge.compact(from: $0, now: now) }
    }

    public func footerText(now: Date) -> String? {
        let parts = [ageText(now: now).map { "Updated \($0)" },
                     next.map { "Next refresh \(RefreshCountdown.text(until: $0, now: now))" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
