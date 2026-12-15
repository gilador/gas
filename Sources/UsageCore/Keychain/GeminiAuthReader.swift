import CryptoKit
import Foundation

public enum GeminiAuthSource: String, Sendable, Equatable {
    case antigravity
    case geminiCLI
}

public struct GeminiAuth: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let accessToken: String
    public let expiresAt: Date?
    /// The account behind the token, so a token refresh keeps it and another account changes it.
    public let accountFingerprint: String
    public let source: GeminiAuthSource
    public let accountEmail: String?
    public let accountTrack: String?

    public init(accessToken: String, expiresAt: Date?, accountFingerprint: String,
                source: GeminiAuthSource = .geminiCLI, accountEmail: String? = nil,
                accountTrack: String? = nil) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
        self.accountFingerprint = accountFingerprint
        self.source = source
        self.accountEmail = accountEmail
        self.accountTrack = accountTrack
    }

    public var description: String {
        if let expiresAt { return "GeminiAuth(source: \(source.rawValue), expiresAt: \(expiresAt))" }
        return "GeminiAuth(source: \(source.rawValue), expiresAt: nil)"
    }
    public var debugDescription: String { description }
}

public enum GeminiAuthError: Error, Equatable {
    case notFound
    case accessDenied
    case unreadable
    case malformed
    case unsupportedAuthType
}

public protocol GeminiAuthReader: Sendable {
    func readGeminiAuth() throws -> GeminiAuth
}

public struct FileGeminiAuthReader: GeminiAuthReader {
    static let antigravityKeychainService = "gemini"
    static let antigravityKeychainAccounts = ["antigravity-unified", "antigravity"]
    static let antigravityKeychainAccount = "antigravity"
    static let keychainService = "gemini-cli-oauth"
    static let keychainAccount = "main-account"
    static let maximumSize = 64 * 1024
    private static let retries = 2
    private static let keychainItemNotFound: Int32 = 44

    private let fileURL: URL
    private let antigravityFileURL: URL
    private let accountsURL: URL
    private let settingsURL: URL
    private let retryDelay: TimeInterval
    private let keychainRunner: SecurityCLITokenReader.Runner?

    public init(fileURL: URL = FileGeminiAuthReader.defaultURL,
                antigravityFileURL: URL? = nil,
                accountsURL: URL? = nil,
                settingsURL: URL? = nil,
                retryDelay: TimeInterval = 0.05,
                keychainRunner: SecurityCLITokenReader.Runner? = SecurityCLITokenReader.runProcess) {
        self.fileURL = fileURL
        let dir = fileURL.deletingLastPathComponent()
        let defaultAntigravity = fileURL.standardizedFileURL == Self.defaultURL.standardizedFileURL
            ? Self.defaultAntigravityURL(geminiDir: dir, environment: ProcessInfo.processInfo.environment)
            : dir.appendingPathComponent("antigravity-cli", isDirectory: true)
                .appendingPathComponent("antigravity-oauth-token")
        self.antigravityFileURL = antigravityFileURL ?? defaultAntigravity
        self.accountsURL = accountsURL ?? dir.appendingPathComponent("google_accounts.json")
        self.settingsURL = settingsURL ?? dir.appendingPathComponent("settings.json")
        self.retryDelay = retryDelay
        self.keychainRunner = keychainRunner
    }

    public static var defaultURL: URL { defaultURL(environment: ProcessInfo.processInfo.environment) }

    public static func defaultURL(environment: [String: String]) -> URL {
        geminiDir(environment: environment).appendingPathComponent("oauth_creds.json")
    }

    public static func defaultAntigravityURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        defaultAntigravityURL(geminiDir: geminiDir(environment: environment), environment: environment)
    }

    private static func defaultAntigravityURL(geminiDir: URL, environment: [String: String]) -> URL {
        if let custom = environment["ANTIGRAVITY_APP_DATA_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true).appendingPathComponent("antigravity-oauth-token")
        }
        return geminiDir
            .appendingPathComponent("antigravity-cli", isDirectory: true)
            .appendingPathComponent("antigravity-oauth-token")
    }

    static func geminiDir(environment: [String: String]) -> URL {
        let base = environment["GEMINI_CLI_HOME"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent(".gemini", isDirectory: true)
    }

    private enum Failure: Error {
        case transient(GeminiAuthError)
        case final(GeminiAuthError)
    }

    private enum KeychainOutcome {
        case found(Data)
        case notFound
        case denied
    }

    public func readGeminiAuth() throws -> GeminiAuth {
        var keychainDenied = false

        for account in Self.antigravityKeychainAccounts {
            switch queryKeychain(service: Self.antigravityKeychainService, account: account) {
            case .found(let data):
                return try GeminiCredentials.parseAntigravityKeychain(data, fallbackAccount: activeAccount())
            case .denied:
                keychainDenied = true
            case .notFound:
                break
            }
        }

        do {
            return try readFileWithRetries(at: antigravityFileURL) {
                try GeminiCredentials.parseAntigravityJSON($0, fallbackAccount: activeAccount())
            }
        } catch GeminiAuthError.notFound {}

        do {
            return try readFileWithRetries(at: fileURL) {
                try GeminiCredentials.parseFile($0, fallbackAccount: activeAccount())
            }
        } catch GeminiAuthError.notFound {}

        switch queryKeychain(service: Self.keychainService, account: Self.keychainAccount) {
        case .found(let data):
            return try GeminiCredentials.parseKeychain(data, fallbackAccount: activeAccount())
        case .denied:
            keychainDenied = true
        case .notFound:
            break
        }

        if keychainDenied {
            throw GeminiAuthError.accessDenied
        }
        if GeminiCredentials.hasUnsupportedAuthType(at: settingsURL) {
            throw GeminiAuthError.unsupportedAuthType
        }
        throw GeminiAuthError.notFound
    }

    private func readFileWithRetries(at url: URL, parse: (Data) throws -> GeminiAuth) throws -> GeminiAuth {
        var attempt = 0
        while true {
            do {
                return try parse(try readOnce(at: url))
            } catch Failure.final(let error) {
                throw error
            } catch Failure.transient(let error) {
                guard attempt < Self.retries else { throw error }
            } catch GeminiAuthError.malformed {
                // The CLI may be mid-write, so a broken file gets the same short retry as a missing one.
                guard attempt < Self.retries else { throw GeminiAuthError.malformed }
            }
            attempt += 1
            if retryDelay > 0 { Thread.sleep(forTimeInterval: retryDelay) }
        }
    }

    private func queryKeychain(service: String, account: String) -> KeychainOutcome {
        guard let keychainRunner else { return .notFound }
        let result: (status: Int32, output: Data)
        do {
            result = try keychainRunner(URL(fileURLWithPath: "/usr/bin/security"),
                                        ["find-generic-password", "-s", service, "-a", account, "-w"])
        } catch {
            return .denied
        }
        switch result.status {
        case 0: return .found(result.output)
        case Self.keychainItemNotFound: return .notFound
        default: return .denied
        }
    }

    private func activeAccount() -> String? {
        guard let data = try? Self.readBoundedRegularFile(at: accountsURL, requireRestrictiveMode: false) else {
            return nil
        }
        return GeminiCredentials.parseActiveAccount(data)
    }

    private func readOnce(at url: URL) throws -> Data {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw errno == ENOENT ? Failure.transient(.notFound) : Failure.final(.unreadable)
        }
        guard Self.isSafe(info, requireRestrictiveMode: true) else { throw Failure.final(.unreadable) }

        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            throw errno == ENOENT ? Failure.transient(.unreadable) : Failure.final(.unreadable)
        }
        defer { close(fd) }
        var opened = stat()
        guard fstat(fd, &opened) == 0, Self.isSafe(opened, requireRestrictiveMode: true) else {
            throw Failure.final(.unreadable)
        }

        let data = try Self.readDescriptor(fd)
        guard !data.isEmpty else { throw Failure.transient(.unreadable) }
        return data
    }

    static func readBoundedRegularFile(at url: URL, requireRestrictiveMode: Bool) throws -> Data {
        var info = stat()
        guard lstat(url.path, &info) == 0, isSafe(info, requireRestrictiveMode: requireRestrictiveMode) else {
            throw GeminiAuthError.unreadable
        }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw GeminiAuthError.unreadable }
        defer { close(fd) }
        var opened = stat()
        guard fstat(fd, &opened) == 0, isSafe(opened, requireRestrictiveMode: requireRestrictiveMode) else {
            throw GeminiAuthError.unreadable
        }
        do {
            return try readDescriptor(fd)
        } catch {
            throw GeminiAuthError.unreadable
        }
    }

    private static func readDescriptor(_ fd: Int32) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while data.count <= maximumSize {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw Failure.final(.unreadable)
            }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        guard data.count <= maximumSize else { throw Failure.final(.unreadable) }
        return data
    }

    private static func isSafe(_ info: stat, requireRestrictiveMode: Bool) -> Bool {
        let basic = (info.st_mode & S_IFMT) == S_IFREG
            && info.st_uid == getuid()
            && info.st_size <= maximumSize
        guard requireRestrictiveMode else { return basic }
        return basic && (info.st_mode & 0o022) == 0
    }
}

enum GeminiCredentials {
    private static let goKeyringBase64Prefix = "go-keyring-base64:"
    private static let goKeyringEncodedPrefix = "go-keyring-encoded:"

    private struct FilePayload: Decodable {
        let accessToken: String?
        let expiryDate: Double?
        let idToken: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiryDate = "expiry_date"
            case idToken = "id_token"
        }
    }

    private struct KeychainPayload: Decodable {
        struct Token: Decodable {
            let accessToken: String?
            let expiresAt: Double?
        }

        let token: Token?
    }

    private enum FlexibleExpiry: Decodable {
        case string(String)
        case number(Double)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .string(text)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else {
                throw DecodingError.typeMismatch(FlexibleExpiry.self,
                                                 .init(codingPath: decoder.codingPath, debugDescription: "Expected string or number"))
            }
        }
    }

    private struct AntigravityPayload: Decodable {
        struct NestedToken: Decodable {
            let accessToken: String?
            let expiry: FlexibleExpiry?
            let idToken: String?

            enum CodingKeys: String, CodingKey {
                case accessToken = "access_token"
                case expiry
                case idToken = "id_token"
            }
        }

        let authMethod: String?
        let idTokenEmail: String?
        let email: String?
        let account: String?
        let idToken: String?
        let token: NestedToken?
        let accessToken: String?
        let expiry: FlexibleExpiry?

        enum CodingKeys: String, CodingKey {
            case authMethod = "auth_method"
            case idTokenEmail = "id_token_email"
            case email
            case account
            case idToken = "id_token"
            case token
            case accessToken = "access_token"
            case expiry
        }
    }

    private struct GoogleAccounts: Decodable {
        let active: String?
    }

    private struct Settings: Decodable {
        struct Security: Decodable {
            struct Auth: Decodable {
                let selectedType: String?
            }
            let auth: Auth?
        }
        let security: Security?
        let selectedAuthType: String?
    }

    static func parseAntigravityKeychain(_ data: Data, fallbackAccount: String? = nil) throws -> GeminiAuth {
        let decoded = try decodeKeychainSecret(data)
        return try parseAntigravityJSON(decoded, fallbackAccount: fallbackAccount)
    }

    static func parseAntigravityJSON(_ data: Data, fallbackAccount: String? = nil) throws -> GeminiAuth {
        let payload: AntigravityPayload
        do {
            payload = try JSONDecoder().decode(AntigravityPayload.self, from: data)
        } catch {
            throw GeminiAuthError.malformed
        }
        let token = payload.token?.accessToken ?? payload.accessToken
        guard let token, isHeaderSafe(token) else {
            throw GeminiAuthError.malformed
        }
        let rawExpiry = payload.token?.expiry ?? payload.expiry
        let expiresAt = parseAntigravityExpiry(rawExpiry)
        let idToken = payload.idToken ?? payload.token?.idToken
        let rawEmail = (payload.idTokenEmail ?? payload.email ?? payload.account)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyEmail = rawEmail.flatMap { $0.isEmpty ? nil : $0 }
        let displayEmail = nonEmptyEmail ?? idToken.flatMap(jwtEmail) ?? fallbackAccount
        let resolvedEmail = nonEmptyEmail.map { "email:\($0.lowercased())" }
        let resolvedFallback = fallbackAccount.map { "email:\($0)" }
        let account = idToken.flatMap(jwtAccount) ?? resolvedEmail ?? resolvedFallback
        let rawTrack = payload.authMethod?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let accountTrack = (rawTrack == "business" || rawTrack == "enterprise") ? "business" : "consumer"
        return GeminiAuth(accessToken: token,
                          expiresAt: expiresAt,
                          accountFingerprint: fingerprint(prefix: "\(FileGeminiAuthReader.antigravityKeychainService)::\(FileGeminiAuthReader.antigravityKeychainAccount)",
                                                          account: account),
                          source: .antigravity,
                          accountEmail: displayEmail,
                          accountTrack: accountTrack)
    }

    static func parseFile(_ data: Data, fallbackAccount: String? = nil) throws -> GeminiAuth {
        let payload: FilePayload
        do {
            payload = try JSONDecoder().decode(FilePayload.self, from: data)
        } catch {
            throw GeminiAuthError.malformed
        }
        guard let token = payload.accessToken, isHeaderSafe(token) else {
            throw GeminiAuthError.malformed
        }
        let expiresAt = try parseExpiry(payload.expiryDate)
        let account = payload.idToken.flatMap(jwtAccount) ?? fallbackAccount
        let displayEmail = payload.idToken.flatMap(jwtEmail) ?? fallbackAccount
        return GeminiAuth(accessToken: token,
                          expiresAt: expiresAt,
                          accountFingerprint: fingerprint(prefix: "\(FileGeminiAuthReader.keychainService)::\(FileGeminiAuthReader.keychainAccount)",
                                                          account: account),
                          source: .geminiCLI,
                          accountEmail: displayEmail)
    }

    static func parseKeychain(_ data: Data, fallbackAccount: String? = nil) throws -> GeminiAuth {
        let decoded = try decodeKeychainSecret(data)
        let payload: KeychainPayload
        do {
            payload = try JSONDecoder().decode(KeychainPayload.self, from: decoded)
        } catch {
            throw GeminiAuthError.malformed
        }
        guard let token = payload.token?.accessToken, isHeaderSafe(token) else {
            throw GeminiAuthError.malformed
        }
        let expiresAt = try parseExpiry(payload.token?.expiresAt)
        return GeminiAuth(accessToken: token,
                          expiresAt: expiresAt,
                          accountFingerprint: fingerprint(prefix: "\(FileGeminiAuthReader.keychainService)::\(FileGeminiAuthReader.keychainAccount)",
                                                          account: fallbackAccount),
                          source: .geminiCLI,
                          accountEmail: fallbackAccount)
    }

    static func parseActiveAccount(_ data: Data) -> String? {
        guard let active = try? JSONDecoder().decode(GoogleAccounts.self, from: data).active?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !active.isEmpty else { return nil }
        return active.lowercased()
    }

    static func hasUnsupportedAuthType(at url: URL) -> Bool {
        guard let data = try? FileGeminiAuthReader.readBoundedRegularFile(at: url, requireRestrictiveMode: false),
              let settings = try? JSONDecoder().decode(Settings.self, from: data),
              let selected = (settings.security?.auth?.selectedType ?? settings.selectedAuthType)?.lowercased()
        else { return false }
        return selected == "gemini-api-key" || selected == "vertex-ai" || selected == "api-key"
    }

    private static func decodeKeychainSecret(_ data: Data) throws -> Data {
        guard !data.isEmpty, data.count <= FileGeminiAuthReader.maximumSize * 2 else {
            throw GeminiAuthError.malformed
        }
        var trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GeminiAuthError.malformed }
        // /usr/bin/security -w prints raw hex when a Keychain secret contains newlines or non-ASCII bytes.
        if !trimmed.hasPrefix("{"),
           !trimmed.hasPrefix(goKeyringBase64Prefix),
           !trimmed.hasPrefix(goKeyringEncodedPrefix),
           let bytes = decodeHex(trimmed) {
            guard bytes.count <= FileGeminiAuthReader.maximumSize else { throw GeminiAuthError.malformed }
            let unwrapped = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if unwrapped.hasPrefix(goKeyringBase64Prefix) || unwrapped.hasPrefix(goKeyringEncodedPrefix) {
                trimmed = unwrapped
            } else {
                return bytes
            }
        }
        if trimmed.hasPrefix(goKeyringBase64Prefix) {
            let encoded = String(trimmed.dropFirst(goKeyringBase64Prefix.count))
            guard !encoded.isEmpty, let bytes = Data(base64Encoded: encoded),
                  bytes.count <= FileGeminiAuthReader.maximumSize else {
                throw GeminiAuthError.malformed
            }
            return bytes
        }
        if trimmed.hasPrefix(goKeyringEncodedPrefix) {
            let hex = String(trimmed.dropFirst(goKeyringEncodedPrefix.count))
            guard let bytes = decodeHex(hex), bytes.count <= FileGeminiAuthReader.maximumSize else {
                throw GeminiAuthError.malformed
            }
            return bytes
        }
        guard trimmed.utf8.count <= FileGeminiAuthReader.maximumSize else {
            throw GeminiAuthError.malformed
        }
        return Data(trimmed.utf8)
    }

    private static func parseAntigravityExpiry(_ raw: FlexibleExpiry?) -> Date? {
        switch raw {
        case .string(let text):
            guard let date = ClaudeDate.parse(text), date.timeIntervalSince1970 > 0 else { return nil }
            return date
        case .number(let value):
            guard value.isFinite, value > 0 else { return nil }
            let seconds = value >= 1_000_000_000_000 ? value / 1000.0 : value
            return Date(timeIntervalSince1970: seconds)
        case nil:
            return nil
        }
    }

    private static func parseExpiry(_ value: Double?) throws -> Date? {
        guard let value else { return nil }
        guard value.isFinite, value > 0 else { throw GeminiAuthError.malformed }
        let seconds = value >= 1_000_000_000_000 ? value / 1000.0 : value
        return Date(timeIntervalSince1970: seconds)
    }

    private static func isHeaderSafe(_ token: String) -> Bool {
        (1...4096).contains(token.utf8.count) && token.utf8.allSatisfy { (0x21...0x7E).contains($0) }
    }

    private static func decodeHex(_ hex: String) -> Data? {
        guard !hex.isEmpty, hex.count.isMultiple(of: 2) else { return nil }
        var bytes = Data()
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    private static func jwtPayload(from jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func jwtAccount(from jwt: String) -> String? {
        guard let object = jwtPayload(from: jwt) else { return nil }
        if let sub = object["sub"] as? String, !sub.isEmpty { return "sub:\(sub)" }
        if let email = object["email"] as? String, !email.isEmpty { return "email:\(email.lowercased())" }
        return nil
    }

    private static func jwtEmail(from jwt: String) -> String? {
        guard let object = jwtPayload(from: jwt),
              let email = (object["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !email.isEmpty else { return nil }
        return email
    }

    private static func fingerprint(prefix: String, account: String?) -> String {
        let identity = "\(prefix)\n\(account ?? "")"
        return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
