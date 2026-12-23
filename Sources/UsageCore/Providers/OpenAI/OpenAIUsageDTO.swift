import Foundation

struct OpenAIUsageResponse: Decodable, Sendable {
    let rateLimit: RateLimit?
    let accountID: String?
    let resetCredits: ResetCredits?

    enum CodingKeys: String, CodingKey {
        case rateLimit = "rate_limit"
        case accountID = "account_id"
        case resetCredits = "rate_limit_reset_credits"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rateLimit = try container.decodeIfPresent(RateLimit.self, forKey: .rateLimit)
        accountID = try? container.decode(String.self, forKey: .accountID)
        resetCredits = try container.decodeIfPresent(ResetCredits.self, forKey: .resetCredits)
    }

    struct ResetCredits: Decodable, Sendable {
        let availableCount: Int?

        enum CodingKeys: String, CodingKey {
            case availableCount = "available_count"
        }

        // An extra field must never fail the decode of the limits.
        init(from decoder: Decoder) {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            availableCount = try? container?.decode(Int.self, forKey: .availableCount)
        }
    }

    struct RateLimit: Decodable, Sendable {
        let primaryWindow: Window?
        let secondaryWindow: Window?

        enum CodingKeys: String, CodingKey {
            case primaryWindow = "primary_window"
            case secondaryWindow = "secondary_window"
        }
    }

    struct Window: Decodable, Sendable {
        let usedPercent: Double
        let limitWindowSeconds: Int?
        let resetAt: Double?

        enum CodingKeys: String, CodingKey {
            case usedPercent = "used_percent"
            case limitWindowSeconds = "limit_window_seconds"
            case resetAt = "reset_at"
        }
    }
}
