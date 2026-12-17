import Foundation

enum GeminiUsageMapper {
    private enum Tier: CaseIterable {
        case pro
        case flash
        case flashLite
        case other

        var id: String {
            switch self {
            case .pro: return "daily_pro"
            case .flash: return "daily_flash"
            case .flashLite: return "daily_flash_lite"
            case .other: return "daily"
            }
        }

        var label: String {
            switch self {
            case .pro: return "Pro (24h)"
            case .flash: return "Flash (24h)"
            case .flashLite: return "Flash Lite (24h)"
            case .other: return "Daily (Gemini)"
            }
        }

        static func classify(_ modelID: String) -> Tier {
            let lower = modelID.lowercased()
            if lower.contains("flash-lite") { return .flashLite }
            if lower.contains("flash") { return .flash }
            if lower.contains("pro") { return .pro }
            return .other
        }
    }

    private enum SummaryWindow {
        case fiveHour
        case weekly
        case other
    }

    static func map(_ buckets: [GeminiQuotaResponse.Bucket]?, warning: Double, critical: Double) -> [UsageLimit] {
        guard let buckets else { return [] }
        var tightest: [Tier: (remaining: Double, resetsAt: Date?)] = [:]
        for bucket in buckets {
            guard let modelID = bucket.modelId, !modelID.isEmpty else { continue }
            let resetsAt = ClaudeDate.parse(bucket.resetTime)
            let clamped: Double
            if let remaining = bucket.resolvedRemainingFraction {
                guard remaining.isFinite else { continue }
                clamped = min(max(remaining, 0), 1)
            } else if resetsAt != nil {
                // Proto3 JSON omits 0.0; an active reset timestamp without remainingFraction means exhausted.
                clamped = 0
            } else {
                continue
            }
            let tier = Tier.classify(modelID)
            if let existing = tightest[tier] {
                if isTighter(clamped, resetsAt: resetsAt, than: existing.remaining, existingReset: existing.resetsAt) {
                    tightest[tier] = (clamped, resetsAt)
                }
            } else {
                tightest[tier] = (clamped, resetsAt)
            }
        }

        return Tier.allCases.compactMap { tier in
            guard let picked = tightest[tier] else { return nil }
            let used = percentUsed(fromRemaining: picked.remaining)
            return UsageLimit(id: tier.id,
                              label: tier.label,
                              percentUsed: used,
                              resetsAt: picked.resetsAt,
                              severity: Severity.from(percent: used, warning: warning, critical: critical))
        }
    }

    static func mapAntigravityPerModel(_ buckets: [GeminiQuotaResponse.Bucket]?, now: Date,
                                       warning: Double, critical: Double) -> [UsageLimit] {
        guard let buckets else { return [] }
        struct ParsedBucket {
            let modelKey: String
            let isArgon: Bool
            let remaining: Double
            let resetsAt: Date?
            let explicitWindow: SummaryWindow
        }

        var parsed: [ParsedBucket] = []
        var earliestResetByModel: [String: Date] = [:]
        for bucket in buckets {
            guard let modelID = bucket.modelId else { continue }
            let lower = modelID.lowercased()
            guard lower.hasPrefix("gemini") else { continue }
            let resetsAt = ClaudeDate.parse(bucket.resetTime)
            let remaining: Double
            if let explicit = bucket.resolvedRemainingFraction {
                guard explicit.isFinite, explicit >= 0 else { continue }
                remaining = min(max(explicit, 0), 1)
            } else if resetsAt != nil {
                // Proto3 JSON omits 0.0; an active reset timestamp without remainingFraction means exhausted.
                remaining = 0
            } else {
                continue
            }
            let explicitWindow = classifyWindow(window: bucket.window, displayName: bucket.displayName,
                                                name: bucket.name, bucketId: bucket.bucketId, id: bucket.id)
            parsed.append(ParsedBucket(modelKey: lower, isArgon: lower.contains("argon"),
                                       remaining: remaining, resetsAt: resetsAt, explicitWindow: explicitWindow))
            if explicitWindow != .weekly, let resetsAt {
                if let current = earliestResetByModel[lower] {
                    if resetsAt < current { earliestResetByModel[lower] = resetsAt }
                } else {
                    earliestResetByModel[lower] = resetsAt
                }
            }
        }

        var mainFiveHour: (remaining: Double, resetsAt: Date?)?
        var mainWeekly: (remaining: Double, resetsAt: Date?)?
        var argonFiveHour: (remaining: Double, resetsAt: Date?)?
        var argonWeekly: (remaining: Double, resetsAt: Date?)?
        for bucket in parsed {
            let isFiveHour: Bool
            switch bucket.explicitWindow {
            case .fiveHour:
                isFiveHour = true
            case .weekly:
                isFiveHour = false
            case .other:
                // Near the weekly reset, both windows can be within 6h; a later reset for the same model is weekly.
                if let resetsAt = bucket.resetsAt,
                   let earliest = earliestResetByModel[bucket.modelKey],
                   resetsAt > earliest {
                    isFiveHour = false
                } else if let resetsAt = bucket.resetsAt {
                    let delta = resetsAt.timeIntervalSince(now)
                    isFiveHour = delta > 0 && delta <= 6 * 3600
                } else {
                    isFiveHour = false
                }
            }
            if bucket.isArgon {
                if isFiveHour {
                    argonFiveHour = pickTighter(argonFiveHour, candidate: (bucket.remaining, bucket.resetsAt))
                } else {
                    argonWeekly = pickTighter(argonWeekly, candidate: (bucket.remaining, bucket.resetsAt))
                }
            } else if isFiveHour {
                mainFiveHour = pickTighter(mainFiveHour, candidate: (bucket.remaining, bucket.resetsAt))
            } else {
                mainWeekly = pickTighter(mainWeekly, candidate: (bucket.remaining, bucket.resetsAt))
            }
        }
        var limits: [UsageLimit] = []
        let hasMain = mainFiveHour != nil || mainWeekly != nil
        let primaryFiveHour = hasMain ? mainFiveHour : argonFiveHour
        let primaryWeekly = hasMain ? mainWeekly : argonWeekly
        if let picked = primaryFiveHour {
            let used = percentUsed(fromRemaining: picked.remaining)
            limits.append(UsageLimit(id: "session", label: "Session (5h)", percentUsed: used,
                                     resetsAt: picked.resetsAt,
                                     severity: Severity.from(percent: used, warning: warning, critical: critical)))
        }
        if let picked = primaryWeekly {
            let used = percentUsed(fromRemaining: picked.remaining)
            limits.append(UsageLimit(id: "weekly_all", label: "Weekly", percentUsed: used,
                                     resetsAt: picked.resetsAt,
                                     severity: Severity.from(percent: used, warning: warning, critical: critical)))
        }
        if hasMain {
            if let picked = argonWeekly {
                let used = percentUsed(fromRemaining: picked.remaining)
                limits.append(UsageLimit(id: "weekly_scoped#Gemini 4 Argon", label: "Weekly (Gemini 4 Argon)",
                                         percentUsed: used, resetsAt: picked.resetsAt,
                                         severity: Severity.from(percent: used, warning: warning, critical: critical)))
            }
            if let picked = argonFiveHour {
                let used = percentUsed(fromRemaining: picked.remaining)
                limits.append(UsageLimit(id: "weekly_scoped#Gemini 4 Argon_5h", label: "Session (Gemini 4 Argon)",
                                         percentUsed: used, resetsAt: picked.resetsAt,
                                         severity: Severity.from(percent: used, warning: warning, critical: critical)))
            }
        }
        return limits
    }

    static func mapSummary(_ groups: [GeminiQuotaSummaryResponse.Group],
                           warning: Double, critical: Double) -> [UsageLimit] {
        guard !groups.isEmpty else { return [] }
        let primaryIndex = groups.firstIndex { isGeminiGroup($0) && !isArgonGroup($0) && !validBuckets(in: $0).isEmpty }
            ?? groups.firstIndex { isGeminiGroup($0) && !validBuckets(in: $0).isEmpty }

        var limits: [UsageLimit] = []
        var usedIDs: Set<String> = []
        if let primaryIndex {
            for limit in mapPrimaryGroup(groups[primaryIndex], warning: warning, critical: critical) {
                usedIDs.insert(limit.id)
                limits.append(limit)
            }
        }
        for (index, group) in groups.enumerated() where index != primaryIndex {
            for limit in mapSecondaryGroup(group, warning: warning, critical: critical) {
                let uniqueID = uniqueLimitID(limit.id, existing: &usedIDs)
                if uniqueID == limit.id {
                    limits.append(limit)
                } else {
                    limits.append(UsageLimit(id: uniqueID, label: limit.label, percentUsed: limit.percentUsed,
                                             resetsAt: limit.resetsAt, severity: limit.severity))
                }
            }
        }
        return limits
    }

    static func hasGeminiGroup(_ groups: [GeminiQuotaSummaryResponse.Group]) -> Bool {
        groups.contains { group in
            isGeminiGroup(group) && !isArgonGroup(group) && !validBuckets(in: group).isEmpty
        }
    }

    static func mergePerModel(_ geminiLimits: [UsageLimit],
                              withSummaryGroups groups: [GeminiQuotaSummaryResponse.Group],
                              warning: Double, critical: Double) -> [UsageLimit] {
        var limits = geminiLimits
        var usedIDs = Set(geminiLimits.map(\.id))
        for group in groups {
            let isArgon = isArgonGroup(group)
            for limit in mapSecondaryGroup(group, warning: warning, critical: critical) {
                if isArgon && usedIDs.contains(limit.id) { continue }
                let uniqueID = uniqueLimitID(limit.id, existing: &usedIDs)
                if uniqueID == limit.id {
                    limits.append(limit)
                } else {
                    limits.append(UsageLimit(id: uniqueID, label: limit.label, percentUsed: limit.percentUsed,
                                             resetsAt: limit.resetsAt, severity: limit.severity))
                }
            }
        }
        return limits
    }

    private static func isGeminiGroup(_ group: GeminiQuotaSummaryResponse.Group) -> Bool {
        if group.resolvedName.lowercased().contains("gemini") { return true }
        return (group.buckets ?? []).contains { bucket in
            let id = (bucket.bucketId ?? bucket.id ?? "").lowercased()
            return id.hasPrefix("gemini")
        }
    }

    private static func isArgonGroup(_ group: GeminiQuotaSummaryResponse.Group) -> Bool {
        if group.resolvedName.lowercased().contains("argon") { return true }
        return (group.buckets ?? []).contains { bucket in
            let id = (bucket.bucketId ?? bucket.id ?? "").lowercased()
            return id.contains("argon")
        }
    }

    private static func mapPrimaryGroup(_ group: GeminiQuotaSummaryResponse.Group,
                                        warning: Double, critical: Double) -> [UsageLimit] {
        let valid = validBuckets(in: group)
        var result: [UsageLimit] = []
        if let session = tightestBucket(in: valid, window: .fiveHour) {
            result.append(makeLimit(id: "session", label: "Session (5h)", bucket: session,
                                    warning: warning, critical: critical))
        }
        if let weekly = tightestBucket(in: valid, window: .weekly) {
            result.append(makeLimit(id: "weekly_all", label: "Weekly", bucket: weekly,
                                    warning: warning, critical: critical))
        }
        if result.isEmpty {
            for (index, bucket) in valid.enumerated() {
                let id = index == 0 ? "session" : "limit_\(index)"
                let label = bucket.resolvedName.isEmpty ? "Quota" : bucket.resolvedName
                result.append(makeLimit(id: id, label: label, bucket: bucket,
                                        warning: warning, critical: critical))
            }
        }
        return result
    }

    private static func mapSecondaryGroup(_ group: GeminiQuotaSummaryResponse.Group,
                                          warning: Double, critical: Double) -> [UsageLimit] {
        let valid = validBuckets(in: group)
        guard !valid.isEmpty else { return [] }
        let name = shortGroupName(group.resolvedName)
        var result: [UsageLimit] = []
        if let weekly = tightestBucket(in: valid, window: .weekly) {
            result.append(makeLimit(id: "weekly_scoped#\(name)", label: "Weekly (\(name))",
                                    bucket: weekly, warning: warning, critical: critical))
        }
        if let session = tightestBucket(in: valid, window: .fiveHour) {
            result.append(makeLimit(id: "weekly_scoped#\(name)_5h", label: "Session (\(name))",
                                    bucket: session, warning: warning, critical: critical))
        }
        if result.isEmpty, let first = valid.first {
            result.append(makeLimit(id: "weekly_scoped#\(name)", label: name,
                                    bucket: first, warning: warning, critical: critical))
        }
        return result
    }

    private static func resolvedRemaining(for bucket: GeminiQuotaSummaryResponse.Bucket) -> Double? {
        guard bucket.disabled != true else { return nil }
        if let value = bucket.resolvedRemainingFraction {
            guard value.isFinite, value >= 0 else { return nil }
            return min(max(value, 0), 1)
        }
        // Proto3 JSON omits 0.0; a non-disabled bucket with a valid reset timestamp is exhausted.
        if ClaudeDate.parse(bucket.resolvedResetTime) != nil {
            return 0
        }
        return nil
    }

    private static func validBuckets(in group: GeminiQuotaSummaryResponse.Group) -> [GeminiQuotaSummaryResponse.Bucket] {
        (group.buckets ?? []).filter { resolvedRemaining(for: $0) != nil }
    }

    private static func tightestBucket(in buckets: [GeminiQuotaSummaryResponse.Bucket],
                                       window: SummaryWindow) -> GeminiQuotaSummaryResponse.Bucket? {
        var picked: (bucket: GeminiQuotaSummaryResponse.Bucket, remaining: Double, resetsAt: Date?)?
        for bucket in buckets where classifyWindow(bucket) == window {
            guard let remaining = resolvedRemaining(for: bucket) else { continue }
            let resetsAt = ClaudeDate.parse(bucket.resolvedResetTime)
            if let current = picked {
                if isTighter(remaining, resetsAt: resetsAt, than: current.remaining, existingReset: current.resetsAt) {
                    picked = (bucket, remaining, resetsAt)
                }
            } else {
                picked = (bucket, remaining, resetsAt)
            }
        }
        return picked?.bucket
    }

    private static func makeLimit(id: String, label: String, bucket: GeminiQuotaSummaryResponse.Bucket,
                                  warning: Double, critical: Double) -> UsageLimit {
        let used = percentUsed(fromRemaining: resolvedRemaining(for: bucket) ?? 0)
        return UsageLimit(id: id,
                          label: label,
                          percentUsed: used,
                          resetsAt: ClaudeDate.parse(bucket.resolvedResetTime),
                          severity: Severity.from(percent: used, warning: warning, critical: critical))
    }

    private static func percentUsed(fromRemaining remaining: Double) -> Double {
        let clamped = min(max(remaining, 0), 1)
        // Strip IEEE 754 noise so exact fractions like 0.98 do not round up by 1%.
        return (((1 - clamped) * 100) * 10_000).rounded() / 10_000
    }

    private static func classifyWindow(_ bucket: GeminiQuotaSummaryResponse.Bucket) -> SummaryWindow {
        classifyWindow(window: bucket.window, displayName: bucket.displayName,
                       name: bucket.name, bucketId: bucket.bucketId, id: bucket.id)
    }

    private static func classifyWindow(window rawWindow: String?, displayName: String?,
                                       name: String?, bucketId: String?, id: String?) -> SummaryWindow {
        let window = rawWindow?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let combined = [displayName, name, bucketId, id]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        if window == "5h" || window == "5hr" || window.contains("five") || window.contains("5h")
            || combined.contains("five hour") || combined.contains("5-hour") || combined.contains("5h") {
            return .fiveHour
        }
        if window == "weekly" || window == "7d" || window == "1w" || window.contains("week")
            || combined.contains("weekly") || combined.contains("week") {
            return .weekly
        }
        return .other
    }

    private static func shortGroupName(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("claude") && lower.contains("gpt") { return "Claude & GPT" }
        let cleaned = name
            .replacingOccurrences(of: " models", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Other" : cleaned
    }

    private static func uniqueLimitID(_ base: String, existing: inout Set<String>) -> String {
        if existing.insert(base).inserted { return base }
        var suffix = 2
        while !existing.insert("\(base)_\(suffix)").inserted { suffix += 1 }
        return "\(base)_\(suffix)"
    }

    private static func pickTighter(_ current: (remaining: Double, resetsAt: Date?)?,
                                    candidate: (remaining: Double, resetsAt: Date?)) -> (remaining: Double, resetsAt: Date?) {
        guard let current else { return candidate }
        return isTighter(candidate.remaining, resetsAt: candidate.resetsAt,
                         than: current.remaining, existingReset: current.resetsAt) ? candidate : current
    }

    private static func isTighter(_ remaining: Double, resetsAt: Date?,
                                  than existing: Double, existingReset: Date?) -> Bool {
        if remaining != existing { return remaining < existing }
        switch (resetsAt, existingReset) {
        case let (lhs?, rhs?): return lhs < rhs
        case (_?, nil): return true
        default: return false
        }
    }
}
