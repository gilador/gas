import Foundation

public enum UsageForecast {
    public static let paceWindow: TimeInterval = 15 * 60
    public static let minimumSpan: TimeInterval = 4 * 60
    public static let minimumRise = 1.0
    public static let horizon: TimeInterval = 5 * 60 * 60
    public static let lowFuel: TimeInterval = 30 * 60
    static let sessionRiseWindow: TimeInterval = 10 * 60
    static let sessionUrgentLeft = 15.0

    public static func emptyAt(limit: UsageLimit, samples: [UsageSample], now: Date) -> Date? {
        let recent = window(samples, length: paceWindow, now: now)
        guard recent.count >= 2, let oldest = recent.first, let newest = recent.last else { return nil }
        let span = newest.at.timeIntervalSince(oldest.at)
        let rise = newest.percentUsed - oldest.percentUsed
        guard span >= minimumSpan, rise >= minimumRise, newest.percentUsed < 100 else { return nil }
        let result = newest.at.addingTimeInterval((100 - newest.percentUsed) / (rise / span))
        guard result > now, result.timeIntervalSince(now) <= horizon else { return nil }
        if let resetsAt = limit.resetsAt, result >= resetsAt { return nil }
        return result
    }

    public static func isLowFuel(_ emptyAt: Date, now: Date) -> Bool {
        let left = emptyAt.timeIntervalSince(now)
        return left > 0 && left < lowFuel
    }

    public static func forecasts(for snapshot: UsageSnapshot, history: UsageHistory, now: Date) -> [String: Date] {
        guard snapshot.status == .ok else { return [:] }
        var result: [String: Date] = [:]
        for limit in snapshot.limits {
            let samples = history.samples(for: snapshot.provider, limitID: limit.id)
            if let date = emptyAt(limit: limit, samples: samples, now: now) { result[limit.id] = date }
        }
        return result
    }

    public static func lowFuelTime(for snapshot: UsageSnapshot, history: UsageHistory, now: Date) -> Date? {
        forecasts(for: snapshot, history: history, now: now)
            .filter { !$0.key.hasPrefix("weekly_scoped") && isLowFuel($0.value, now: now) }
            .values.min()
    }

    public static func isUrgent(_ snapshot: UsageSnapshot, history: UsageHistory, now: Date) -> Bool {
        guard snapshot.status == .ok, !history.isFastSamplingPaused(snapshot.provider, now: now) else { return false }
        if lowFuelTime(for: snapshot, history: history, now: now) != nil { return true }
        guard let session = snapshot.sessionLimit, 100 - session.percentUsed < sessionUrgentLeft else { return false }
        let recent = window(history.samples(for: snapshot.provider, limitID: session.id),
                            length: sessionRiseWindow, now: now)
        guard let oldest = recent.first, let newest = recent.last else { return false }
        return newest.percentUsed - oldest.percentUsed >= minimumRise
    }

    public static func text(until date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        guard seconds >= 60 else { return "<1m" }
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    private static func window(_ samples: [UsageSample], length: TimeInterval, now: Date) -> [UsageSample] {
        let start = now.addingTimeInterval(-length)
        return samples.filter { $0.at >= start && $0.at <= now }.sorted { $0.at < $1.at }
    }
}
