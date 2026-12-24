import Foundation

public enum GeminiAuthSource: String, Sendable, Equatable {
    case antigravity
    case geminiCLI
}

public struct GeminiAuth: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public static let expiryMargin: TimeInterval = 60

    public let accessToken: String
    public let expiresAt: Date?
    /// The account behind the token, so a token refresh keeps it and another account changes it; nil when unknown.
    public let accountFingerprint: String?
    public let source: GeminiAuthSource
    public let accountEmail: String?
    public let accountTrack: String?

    public init(accessToken: String, expiresAt: Date?, accountFingerprint: String?,
                source: GeminiAuthSource = .geminiCLI, accountEmail: String? = nil,
                accountTrack: String? = nil) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
        self.accountFingerprint = accountFingerprint
        self.source = source
        self.accountEmail = accountEmail
        self.accountTrack = accountTrack
    }

    public func isExpired(at date: Date, margin: TimeInterval = GeminiAuth.expiryMargin) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt <= date.addingTimeInterval(margin)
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
    func resetKeychainDenial()
}

public extension GeminiAuthReader {
    func resetKeychainDenial() {}
}

public struct FileGeminiAuthReader: GeminiAuthReader {
    static let antigravityKeychainService = "gemini"
    static let antigravityKeychainAccounts = ["antigravity-unified", "antigravity"]
    static let antigravityKeychainAccount = "antigravity"
    static let keychainService = "gemini-cli-oauth"
    static let keychainAccount = "main-account"
    static let maximumSize = 64 * 1024
    public static let defaultKeychainTimeout: TimeInterval = 15
    private static let retries = 2
    private static let keychainItemNotFound: Int32 = 44

    public typealias KeychainRunner = @Sendable (_ executable: URL, _ arguments: [String]) throws -> (status: Int32, output: Data)

    private final class KeychainDenialState: @unchecked Sendable {
        private let lock = NSLock()
        private var denied = false

        var isDenied: Bool {
            lock.lock(); defer { lock.unlock() }
            return denied
        }

        func markDenied() {
            lock.lock(); defer { lock.unlock() }
            denied = true
        }

        func reset() {
            lock.lock(); defer { lock.unlock() }
            denied = false
        }
    }

    private final class TimeoutFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false

        var timedOut: Bool {
            lock.lock(); defer { lock.unlock() }
            return value
        }

        func mark() {
            lock.lock(); defer { lock.unlock() }
            value = true
        }
    }

    private let fileURL: URL
    private let antigravityFileURL: URL
    private let accountsURL: URL
    private let settingsURL: URL
    private let retryDelay: TimeInterval
    private let keychainRunner: KeychainRunner?
    private let now: @Sendable () -> Date
    private let includeAccountEmail: @Sendable () -> Bool
    private let denialState = KeychainDenialState()

    public init(fileURL: URL = FileGeminiAuthReader.defaultURL,
                antigravityFileURL: URL? = nil,
                accountsURL: URL? = nil,
                settingsURL: URL? = nil,
                retryDelay: TimeInterval = 0.05,
                keychainRunner: KeychainRunner? = FileGeminiAuthReader.defaultKeychainRunner,
                now: @escaping @Sendable () -> Date = { Date() },
                includeAccountEmail: @escaping @Sendable () -> Bool = { false }) {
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
        self.now = now
        self.includeAccountEmail = includeAccountEmail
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

    public static let defaultKeychainRunner: KeychainRunner = { executable, arguments in
        try runKeychainProcess(executable: executable, arguments: arguments, timeout: defaultKeychainTimeout)
    }

    public static func runKeychainProcess(executable: URL, arguments: [String],
                                          timeout: TimeInterval = defaultKeychainTimeout) throws -> (status: Int32, output: Data) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let flag = TimeoutFlag()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + max(timeout, 0.01))
        timer.setEventHandler {
            flag.mark()
            if process.isRunning { process.terminate() }
        }

        try process.run()
        try? output.fileHandleForWriting.close()
        timer.resume()
        defer { timer.cancel() }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if flag.timedOut || process.terminationReason != .exit {
            return (-1, Data())
        }
        return (process.terminationStatus, data)
    }

    public func resetKeychainDenial() {
        denialState.reset()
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
        let currentTime = now()
        let includeEmail = includeAccountEmail()
        var cachedFallbackAccount: String??
        let fallbackAccount: () -> String? = {
            if let cached = cachedFallbackAccount { return cached }
            let resolved = activeAccount()
            cachedFallbackAccount = .some(resolved)
            return resolved
        }

        // Token files take precedence so refreshing never triggers macOS Keychain prompts when a file exists.
        var anyFileExisted = false
        var expiredFileFallback: GeminiAuth?
        var firstFileError: GeminiAuthError?

        let fileSources: [(URL, (Data) throws -> GeminiAuth)] = [
            (antigravityFileURL, { try GeminiCredentials.parseAntigravityJSON($0, fallbackAccount: fallbackAccount(), includeEmail: includeEmail) }),
            (fileURL, { try GeminiCredentials.parseFile($0, fallbackAccount: fallbackAccount(), includeEmail: includeEmail) })
        ]
        for (url, parse) in fileSources {
            do {
                let auth = try readFileWithRetries(at: url, parse: parse)
                anyFileExisted = true
                if !auth.isExpired(at: currentTime) {
                    return auth
                }
                if expiredFileFallback == nil { expiredFileFallback = auth }
            } catch GeminiAuthError.notFound {
                continue
            } catch let error as GeminiAuthError {
                anyFileExisted = true
                if firstFileError == nil { firstFileError = error }
            }
        }

        if anyFileExisted {
            if let expiredFileFallback { return expiredFileFallback }
            throw firstFileError ?? .unreadable
        }

        if denialState.isDenied {
            throw GeminiAuthError.accessDenied
        }

        var expiredKeychainFallback: GeminiAuth?
        var firstKeychainError: GeminiAuthError?
        var keychainDenied = false

        let keychainSources: [(service: String, account: String, parse: (Data) throws -> GeminiAuth)] =
            Self.antigravityKeychainAccounts.map { account in
                (Self.antigravityKeychainService, account, {
                    try GeminiCredentials.parseAntigravityKeychain($0, fallbackAccount: fallbackAccount(), includeEmail: includeEmail)
                })
            } + [(Self.keychainService, Self.keychainAccount, {
                try GeminiCredentials.parseKeychain($0, fallbackAccount: fallbackAccount(), includeEmail: includeEmail)
            })]

        for source in keychainSources {
            switch queryKeychain(service: source.service, account: source.account) {
            case .found(let data):
                do {
                    let auth = try source.parse(data)
                    if !auth.isExpired(at: currentTime) {
                        return auth
                    }
                    if expiredKeychainFallback == nil { expiredKeychainFallback = auth }
                } catch let error as GeminiAuthError {
                    if firstKeychainError == nil { firstKeychainError = error }
                }
            case .notFound:
                continue
            case .denied:
                denialState.markDenied()
                keychainDenied = true
            }
            if keychainDenied { break }
        }

        if let expiredKeychainFallback {
            return expiredKeychainFallback
        }
        if keychainDenied {
            throw GeminiAuthError.accessDenied
        }
        if let firstKeychainError {
            throw firstKeychainError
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
        #if os(Windows)
        return .notFound
        #else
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
        #endif
    }

    private func activeAccount() -> String? {
        guard let data = try? Self.readBoundedRegularFile(at: accountsURL, requireRestrictiveMode: false) else {
            return nil
        }
        return GeminiCredentials.parseActiveAccount(data)
    }

    private func readOnce(at url: URL) throws -> Data {
        #if os(Windows)
        switch SignInFileWindows.read(url, maximumSize: Self.maximumSize) {
        case .data(let data):
            guard !data.isEmpty else { throw Failure.transient(.unreadable) }
            return data
        case .notFound: throw Failure.transient(.notFound)
        case .busy: throw Failure.transient(.unreadable)
        case .tooLarge, .refused: throw Failure.final(.unreadable)
        }
        #else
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
        #endif
    }

    static func readBoundedRegularFile(at url: URL, requireRestrictiveMode: Bool) throws -> Data {
        #if os(Windows)
        guard case .data(let data) = SignInFileWindows.read(url, maximumSize: maximumSize) else {
            throw GeminiAuthError.unreadable
        }
        return data
        #else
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
        #endif
    }

    #if !os(Windows)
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
    #endif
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

    static func parseAntigravityKeychain(_ data: Data, fallbackAccount: String? = nil,
                                         includeEmail: Bool = false) throws -> GeminiAuth {
        let decoded = try decodeKeychainSecret(data)
        return try parseAntigravityJSON(decoded, fallbackAccount: fallbackAccount, includeEmail: includeEmail)
    }

    static func parseAntigravityJSON(_ data: Data, fallbackAccount: String? = nil,
                                     includeEmail: Bool = false) throws -> GeminiAuth {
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
        let displayEmail = includeEmail ? (nonEmptyEmail ?? idToken.flatMap(jwtEmail) ?? fallbackAccount) : nil
        let account = idToken.flatMap(jwtAccount)
            ?? normalizedEmailIdentity(nonEmptyEmail)
            ?? normalizedEmailIdentity(fallbackAccount)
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

    static func parseFile(_ data: Data, fallbackAccount: String? = nil,
                          includeEmail: Bool = false) throws -> GeminiAuth {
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
        let account = payload.idToken.flatMap(jwtAccount) ?? normalizedEmailIdentity(fallbackAccount)
        let displayEmail = includeEmail ? (payload.idToken.flatMap(jwtEmail) ?? fallbackAccount) : nil
        return GeminiAuth(accessToken: token,
                          expiresAt: expiresAt,
                          accountFingerprint: fingerprint(prefix: "\(FileGeminiAuthReader.keychainService)::\(FileGeminiAuthReader.keychainAccount)",
                                                          account: account),
                          source: .geminiCLI,
                          accountEmail: displayEmail)
    }

    static func parseKeychain(_ data: Data, fallbackAccount: String? = nil,
                              includeEmail: Bool = false) throws -> GeminiAuth {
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
        let account = normalizedEmailIdentity(fallbackAccount)
        let displayEmail = includeEmail ? fallbackAccount : nil
        return GeminiAuth(accessToken: token,
                          expiresAt: expiresAt,
                          accountFingerprint: fingerprint(prefix: "\(FileGeminiAuthReader.keychainService)::\(FileGeminiAuthReader.keychainAccount)",
                                                          account: account),
                          source: .geminiCLI,
                          accountEmail: displayEmail)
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
        if let email = object["email"] as? String, !email.isEmpty { return normalizedEmailIdentity(email) }
        return nil
    }

    private static func jwtEmail(from jwt: String) -> String? {
        guard let object = jwtPayload(from: jwt),
              let email = (object["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !email.isEmpty else { return nil }
        return email
    }

    private static func normalizedEmailIdentity(_ email: String?) -> String? {
        guard let trimmed = email?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return "email:\(trimmed.lowercased())"
    }

    private static func fingerprint(prefix: String, account: String?) -> String? {
        guard let account, !account.isEmpty else { return nil }
        let identity = "\(prefix)\n\(account)"
        return Hashing.sha256(Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
