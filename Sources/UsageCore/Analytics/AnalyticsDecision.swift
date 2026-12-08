import Foundation

public struct AnalyticsGate: Equatable, Sendable {
    public var hasKey: Bool
    public var disabled: Bool
    public var doNotTrack: String?
    public var noticeSeenRevision: Int?
    public var noticeRevision: Int
    public var detailsEnabled: Bool
    public var lastSend: Date?

    public init(
        hasKey: Bool,
        disabled: Bool,
        doNotTrack: String?,
        noticeSeenRevision: Int?,
        noticeRevision: Int,
        detailsEnabled: Bool,
        lastSend: Date?
    ) {
        self.hasKey = hasKey
        self.disabled = disabled
        self.doNotTrack = doNotTrack
        self.noticeSeenRevision = noticeSeenRevision
        self.noticeRevision = noticeRevision
        self.detailsEnabled = detailsEnabled
        self.lastSend = lastSend
    }
}

public enum AnalyticsPlan: Equatable, Sendable {
    case skip
    case activeOnly
    case activeAndDetails
}

public enum AnalyticsDecision {
    public static let interval: TimeInterval = 86_400

    public static func doNotTrack(_ value: String?) -> Bool {
        guard let value, !value.isEmpty else { return false }
        return value != "0"
    }

    public static func collectsDetails(disabled: Bool, detailsEnabled: Bool, doNotTrack: String?) -> Bool {
        !disabled && detailsEnabled && !Self.doNotTrack(doNotTrack)
    }

    public static func plan(_ gate: AnalyticsGate, now: Date) -> AnalyticsPlan {
        guard gate.hasKey, !gate.disabled, !doNotTrack(gate.doNotTrack) else { return .skip }
        guard let seen = gate.noticeSeenRevision, seen >= gate.noticeRevision else { return .skip }
        if let last = gate.lastSend, last <= now, now.timeIntervalSince(last) < interval { return .skip }
        return gate.detailsEnabled ? .activeAndDetails : .activeOnly
    }
}
