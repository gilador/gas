import Foundation

struct ClaudeCredentials: Codable, Sendable {
    struct OAuth: Codable, Sendable {
        let accessToken: String
        let expiresAt: Double?   // epoch milliseconds
    }
    let claudeAiOauth: OAuth

    var token: ClaudeToken {
        let expiry = claudeAiOauth.expiresAt
            .flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        return ClaudeToken(accessToken: claudeAiOauth.accessToken, expiresAt: expiry)
    }

    static func parse(_ data: Data) throws -> ClaudeToken {
        guard let token = try? JSONDecoder().decode(ClaudeCredentials.self, from: data).token else {
            throw TokenReaderError.malformed
        }
        // Claude Code empties the token when it cannot renew it.
        guard !token.accessToken.isEmpty else { throw TokenReaderError.notFound }
        return token
    }
}
