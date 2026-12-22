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

    struct ResetCredits: Decodable, Sendable {
        let availableCount: Int?

        enum CodingKeys: String, CodingKey {
            case availableCount = "available_count"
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
