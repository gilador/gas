import Foundation

struct CodexCredentials: Decodable, Sendable {
    struct Tokens: Decodable, Sendable {
        let accessToken: String?
        let accountId: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case accountId = "account_id"
        }
    }

    private struct FullCredentials: Decodable, Sendable {
        struct Tokens: Decodable, Sendable {
            let accessToken: String?
            let idToken: String?
            let accountId: String?

            enum CodingKeys: String, CodingKey {
                case accessToken = "access_token"
                case idToken = "id_token"
                case accountId = "account_id"
            }
        }

        let tokens: Tokens?
    }

    let tokens: Tokens?

    static func parse(_ data: Data, includeEmail: Bool = false) throws -> CodexAuth {
        if includeEmail {
            let credentials: FullCredentials
            do {
                credentials = try JSONDecoder().decode(FullCredentials.self, from: data)
            } catch {
                throw TokenReaderError.malformed
            }
            guard let token = credentials.tokens?.accessToken, !token.isEmpty else {
                throw TokenReaderError.notFound
            }
            let email = credentials.tokens?.idToken.flatMap(JWTClaims.email) ?? JWTClaims.email(of: token)
            return CodexAuth(accessToken: token,
                             accountID: credentials.tokens?.accountId,
                             expiresAt: JWTClaims.expiry(of: token),
                             accountEmail: email)
        }

        let credentials: CodexCredentials
        do {
            credentials = try JSONDecoder().decode(CodexCredentials.self, from: data)
        } catch {
            throw TokenReaderError.malformed
        }
        guard let token = credentials.tokens?.accessToken, !token.isEmpty else {
            throw TokenReaderError.notFound
        }
        return CodexAuth(accessToken: token,
                         accountID: credentials.tokens?.accountId,
                         expiresAt: JWTClaims.expiry(of: token))
    }
}

enum JWTClaims {
    static func payload(of jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func expiry(of jwt: String) -> Date? {
        guard let object = payload(of: jwt),
              let exp = object["exp"] as? Double else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    static func email(of jwt: String) -> String? {
        guard let object = payload(of: jwt) else { return nil }
        let direct = (object["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct, !direct.isEmpty { return direct }
        if let profile = object["https://api.openai.com/profile"] as? [String: Any],
           let nested = (profile["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !nested.isEmpty {
            return nested
        }
        return nil
    }
}
