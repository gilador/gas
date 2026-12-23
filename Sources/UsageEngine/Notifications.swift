import Foundation
import UsageCore

/// The texts of the Mac app's notifications, one per limit at its strongest level in a batch.
public enum NotificationTexts {
    public static func messages(for crossings: [ThresholdCrossing]) -> [NotifyMessage] {
        var strongest: [String: ThresholdCrossing] = [:]
        for crossing in crossings {
            let key = "\(crossing.provider.rawValue)#\(Sanitizer.label(crossing.limit.id))"
            if strongest[key]?.level == .critical { continue }
            strongest[key] = crossing
        }
        return strongest.sorted { $0.key < $1.key }.map { key, crossing in
            NotifyMessage(id: "\(key)#\(crossing.level.rawValue)",
                          provider: crossing.provider.rawValue,
                          title: "\(crossing.provider.displayName) · \(Sanitizer.label(crossing.limit.label)) at \(crossing.limit.displayPercent)%",
                          body: crossing.level == .critical
                              ? "Critical gas limit reached (\(Int(crossing.threshold))%)."
                              : "Running low: past the \(Int(crossing.threshold))% warning.",
                          level: crossing.level == .critical ? .critical : .warning)
        }
    }

    public static func messages(for warnings: [LowFuelWarning], now: Date) -> [NotifyMessage] {
        warnings.map { warning in
            let minutes = max(1, Int((warning.emptyAt.timeIntervalSince(now) / 60).rounded()))
            return NotifyMessage(id: "\(warning.provider.rawValue)#\(Sanitizer.label(warning.limit.id))#lowfuel",
                                 provider: warning.provider.rawValue,
                                 title: "\(warning.provider.displayName) · \(Sanitizer.label(warning.limit.label))",
                                 body: "About \(minutes) min left at this pace.",
                                 level: .lowFuel)
        }
    }

    public static func message(for notice: ResetNotice) -> NotifyMessage {
        NotifyMessage(id: "\(notice.provider.rawValue)#reset", provider: notice.provider.rawValue,
                      title: notice.title, body: notice.body, level: .reset)
    }
}
