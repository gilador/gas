import Foundation

struct GeminiQuotaResponse: Decodable, Sendable {
    let buckets: [Bucket]?

    struct Bucket: Decodable, Sendable {
        let modelId: String?
        let bucketId: String?
        let id: String?
        let displayName: String?
        let name: String?
        let window: String?
        let remainingFraction: Double?
        let remaining: GeminiQuotaSummaryResponse.Remaining?
        let resetTime: String?
        let tokenType: String?

        init(modelId: String?, remainingFraction: Double?, resetTime: String?, tokenType: String?,
             remaining: GeminiQuotaSummaryResponse.Remaining? = nil,
             bucketId: String? = nil, id: String? = nil,
             displayName: String? = nil, name: String? = nil, window: String? = nil) {
            self.modelId = modelId
            self.bucketId = bucketId
            self.id = id
            self.displayName = displayName
            self.name = name
            self.window = window
            self.remainingFraction = remainingFraction
            self.remaining = remaining
            self.resetTime = resetTime
            self.tokenType = tokenType
        }

        var resolvedRemainingFraction: Double? {
            remainingFraction ?? remaining?.remainingFraction
        }
    }
}

struct GeminiQuotaSummaryResponse: Decodable, Sendable {
    let response: Payload?
    let summary: Payload?
    let groups: [Group]?

    var resolvedGroups: [Group] {
        response?.groups ?? summary?.groups ?? groups ?? []
    }

    struct Payload: Decodable, Sendable {
        let groups: [Group]?
    }

    struct Group: Decodable, Sendable {
        let displayName: String?
        let name: String?
        let buckets: [Bucket]?

        var resolvedName: String {
            (displayName ?? name)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
    }

    struct Remaining: Decodable, Sendable {
        let remainingFraction: Double?

        private enum CodingKeys: String, CodingKey {
            case remainingFraction
            case oneofCase = "case"
            case value
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let value = try container.decodeIfPresent(Double.self, forKey: .remainingFraction) {
                remainingFraction = value
                return
            }
            let oneof = try container.decodeIfPresent(String.self, forKey: .oneofCase)
            remainingFraction = oneof == "remainingFraction"
                ? try container.decodeIfPresent(Double.self, forKey: .value) : nil
        }
    }

    struct Bucket: Decodable, Sendable {
        let bucketId: String?
        let id: String?
        let displayName: String?
        let name: String?
        let window: String?
        let remainingFraction: Double?
        let remainingFractionSnake: Double?
        let remaining: Remaining?
        let resetTime: String?
        let resetTimeSnake: String?
        let disabled: Bool?

        enum CodingKeys: String, CodingKey {
            case bucketId, id, displayName, name, window, remainingFraction, remaining, resetTime, disabled
            case remainingFractionSnake = "remaining_fraction"
            case resetTimeSnake = "reset_time"
        }

        var resolvedRemainingFraction: Double? {
            remainingFraction ?? remainingFractionSnake ?? remaining?.remainingFraction
        }

        var resolvedResetTime: String? {
            resetTime ?? resetTimeSnake
        }

        var resolvedName: String {
            (displayName ?? name ?? bucketId ?? id)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
    }
}

struct GeminiLoadCodeAssistResponse: Decodable, Sendable {
    let cloudaicompanionProject: String?
}
