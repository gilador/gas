import XCTest
import Foundation
@testable import UsageCore

final class GeminiAuthReaderTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var authURL: URL { dir.appendingPathComponent("oauth_creds.json") }
    private var accountsURL: URL { dir.appendingPathComponent("google_accounts.json") }
    private var settingsURL: URL { dir.appendingPathComponent("settings.json") }

    private func reader(url: URL? = nil,
                        keychainRunner: SecurityCLITokenReader.Runner? = nil) -> FileGeminiAuthReader {
        FileGeminiAuthReader(fileURL: url ?? authURL, retryDelay: 0, keychainRunner: keychainRunner)
    }

    private func write(_ data: Data, to target: URL? = nil, mode: Int = 0o600) throws {
        let dest = target ?? authURL
        try data.write(to: dest)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: dest.path)
    }

    private func write(_ text: String, to target: URL? = nil, mode: Int = 0o600) throws {
        try write(Data(text.utf8), to: target, mode: mode)
    }

    private func jwt(sub: String? = "user-placeholder-1", email: String? = "user@example.com") -> String {
        var claims: [String: String] = [:]
        if let sub { claims["sub"] = sub }
        if let email { claims["email"] = email }
        let header = Data(#"{"alg":"none"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let payloadData = try! JSONSerialization.data(withJSONObject: claims)
        let payload = payloadData.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(header).\(payload).sig"
    }

    private func creds(token: String = "SECRET-MARKER-1", expiryMs: Double? = 1_767_628_550_809,
                       idToken: String? = nil) -> String {
        var fields = [
            #""access_token":"\#(token)""#,
            #""refresh_token":"SECRET-MARKER-REFRESH""#,
            #""token_type":"Bearer""#
        ]
        if let expiryMs { fields.append(#""expiry_date":\#(expiryMs)"#) }
        if let idToken { fields.append(#""id_token":"\#(idToken)""#) }
        return "{\(fields.joined(separator: ","))}"
    }

    private func assertThrows(_ expected: GeminiAuthError,
                              keychainRunner: SecurityCLITokenReader.Runner? = nil,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try reader(keychainRunner: keychainRunner).readGeminiAuth(), file: file, line: line) {
            XCTAssertEqual($0 as? GeminiAuthError, expected, file: file, line: line)
        }
    }

    func testReadsGeminiOAuthCredsFixture() throws {
        try write(try Fixtures.data("gemini_oauth_creds"))
        let auth = try reader().readGeminiAuth()
        XCTAssertEqual(auth.accessToken, "SECRET-MARKER-1")
        XCTAssertEqual(auth.accountEmail, "user@example.com")
        XCTAssertEqual(auth.expiresAt?.timeIntervalSince1970 ?? 0, 1_767_628_550.809, accuracy: 0.001)
        XCTAssertEqual(auth.accountFingerprint.count, 64)
    }

    func testMissingFileIsNotFound() {
        assertThrows(.notFound)
    }

    func testMissingFileFallsBackToKeychain() throws {
        let keychainJSON = #"{"serverName":"main-account","token":{"accessToken":"SECRET-MARKER-KC","refreshToken":"SECRET-MARKER-REFRESH","expiresAt":1767628550809}}"#
        let auth = try reader(keychainRunner: { executable, args in
            XCTAssertEqual(executable.path, "/usr/bin/security")
            if args == ["find-generic-password", "-s", "gemini", "-a", "antigravity-unified", "-w"]
                || args == ["find-generic-password", "-s", "gemini", "-a", "antigravity", "-w"] {
                return (44, Data())
            }
            XCTAssertEqual(args, ["find-generic-password", "-s", "gemini-cli-oauth", "-a", "main-account", "-w"])
            return (0, Data(keychainJSON.utf8))
        }).readGeminiAuth()
        XCTAssertEqual(auth.accessToken, "SECRET-MARKER-KC")
        XCTAssertEqual(auth.source, .geminiCLI)
        XCTAssertEqual(auth.expiresAt?.timeIntervalSince1970 ?? 0, 1_767_628_550.809, accuracy: 0.001)
    }

    func testReadsAntigravityUnifiedKeychainAheadOfLegacyAntigravity() throws {
        try write(try Fixtures.data("gemini_oauth_creds"))
        let unifiedJSON = #"{"auth_method":"consumer","id_token_email":"Unified@Example.com","token":{"access_token":"SECRET-MARKER-UNIFIED","refresh_token":"SECRET-MARKER-REFRESH","expiry":"2026-12-15T10:00:00Z"}}"#
        let legacyJSON = #"{"auth_method":"consumer","id_token_email":"Legacy@Example.com","token":{"access_token":"SECRET-MARKER-LEGACY","refresh_token":"SECRET-MARKER-REFRESH","expiry":"2026-12-09T10:00:00Z"}}"#
        let unifiedEncoded = "go-keyring-base64:" + Data(unifiedJSON.utf8).base64EncodedString()
        let legacyEncoded = "go-keyring-base64:" + Data(legacyJSON.utf8).base64EncodedString()
        var queriedAccounts: [String] = []
        let auth = try reader(keychainRunner: { executable, args in
            XCTAssertEqual(executable.path, "/usr/bin/security")
            if args == ["find-generic-password", "-s", "gemini", "-a", "antigravity-unified", "-w"] {
                queriedAccounts.append("antigravity-unified")
                return (0, Data(unifiedEncoded.utf8))
            }
            if args == ["find-generic-password", "-s", "gemini", "-a", "antigravity", "-w"] {
                queriedAccounts.append("antigravity")
                return (0, Data(legacyEncoded.utf8))
            }
            return (44, Data())
        }).readGeminiAuth()
        XCTAssertEqual(queriedAccounts, ["antigravity-unified"])
        XCTAssertEqual(auth.accessToken, "SECRET-MARKER-UNIFIED")
        XCTAssertEqual(auth.source, .antigravity)
        XCTAssertEqual(auth.accountEmail, "Unified@Example.com")
        XCTAssertEqual(auth.accountTrack, "consumer")
        XCTAssertEqual(auth.expiresAt, ISO8601DateFormatter().date(from: "2026-12-15T10:00:00Z"))
        XCTAssertEqual(auth.accountFingerprint.count, 64)
        XCTAssertFalse(auth.accountFingerprint.contains("SECRET-MARKER"))
        XCTAssertFalse(auth.description.contains("SECRET-MARKER"))
        XCTAssertFalse(auth.description.contains("Unified@Example.com"))
    }

    func testReadsAntigravityKeychainBase64AheadOfGeminiCLIFile() throws {
        try write(try Fixtures.data("gemini_oauth_creds"))
        let agyJSON = #"{"auth_method":"consumer","id_token_email":"User@Example.com","token":{"access_token":"SECRET-MARKER-AGY","refresh_token":"SECRET-MARKER-REFRESH","expiry":"2026-12-09T10:00:00Z"}}"#
        let encoded = "go-keyring-base64:" + Data(agyJSON.utf8).base64EncodedString()
        let auth = try reader(keychainRunner: { executable, args in
            XCTAssertEqual(executable.path, "/usr/bin/security")
            if args == ["find-generic-password", "-s", "gemini", "-a", "antigravity-unified", "-w"] {
                return (44, Data())
            }
            XCTAssertEqual(args, ["find-generic-password", "-s", "gemini", "-a", "antigravity", "-w"])
            return (0, Data(encoded.utf8))
        }).readGeminiAuth()
        XCTAssertEqual(auth.accessToken, "SECRET-MARKER-AGY")
        XCTAssertEqual(auth.source, .antigravity)
        XCTAssertEqual(auth.expiresAt, ISO8601DateFormatter().date(from: "2026-12-09T10:00:00Z"))
        XCTAssertEqual(auth.accountFingerprint.count, 64)
        XCTAssertFalse(auth.accountFingerprint.contains("SECRET-MARKER"))
    }

    func testReadsAntigravityKeychainHexEncodedAndZeroTimeExpiry() throws {
        let agyJSON = #"{"token":{"access_token":"SECRET-MARKER-HEX","expiry":"0001-01-01T00:00:00Z"}}"#
        let hex = "go-keyring-encoded:" + Data(agyJSON.utf8).map { String(format: "%02x", $0) }.joined()
        let auth = try reader(keychainRunner: { _, _ in (0, Data(hex.utf8)) }).readGeminiAuth()
        XCTAssertEqual(auth.accessToken, "SECRET-MARKER-HEX")
        XCTAssertEqual(auth.source, .antigravity)
        XCTAssertNil(auth.expiresAt)
    }

    func testReadsAntigravityFileFallback() throws {
        let agyDir = dir.appendingPathComponent("antigravity-cli", isDirectory: true)
        try FileManager.default.createDirectory(at: agyDir, withIntermediateDirectories: true)
        let agyFile = agyDir.appendingPathComponent("antigravity-oauth-token")
        let agyJSON = #"{"token":{"access_token":"SECRET-MARKER-FILE","expiry":"2026-12-09T10:00:00Z"},"id_token_email":"dev@example.com"}"#
        try write(agyJSON, to: agyFile, mode: 0o600)
        let auth = try FileGeminiAuthReader(fileURL: authURL, antigravityFileURL: agyFile,
                                            retryDelay: 0, keychainRunner: { _, _ in (44, Data()) }).readGeminiAuth()
        XCTAssertEqual(auth.accessToken, "SECRET-MARKER-FILE")
        XCTAssertEqual(auth.source, .antigravity)
    }

    func testKeychainDeniedWhenNoFallbackExistsThrowsAccessDenied() {
        assertThrows(.accessDenied, keychainRunner: { _, _ in (128, Data()) })
    }

    func testAntigravityFingerprintSurvivesTokenRefreshAndChangesWithEmail() throws {
        let firstJSON = #"{"id_token_email":"one@example.com","token":{"access_token":"SECRET-MARKER-1","expiry":"2026-12-09T10:00:00Z"}}"#
        let refreshedJSON = #"{"id_token_email":"ONE@example.com","token":{"access_token":"SECRET-MARKER-2","expiry":"2026-12-09T11:00:00Z"}}"#
        let secondAccountJSON = #"{"id_token_email":"two@example.com","token":{"access_token":"SECRET-MARKER-2","expiry":"2026-12-09T11:00:00Z"}}"#
        let first = try GeminiCredentials.parseAntigravityJSON(Data(firstJSON.utf8))
        let refreshed = try GeminiCredentials.parseAntigravityJSON(Data(refreshedJSON.utf8))
        let second = try GeminiCredentials.parseAntigravityJSON(Data(secondAccountJSON.utf8))
        XCTAssertEqual(first.accountFingerprint, refreshed.accountFingerprint)
        XCTAssertNotEqual(first.accountFingerprint, second.accountFingerprint)
    }

    func testReadsAntigravityNumericExpiryAndBareHexKeychainOutput() throws {
        let prettyJSON = "{\n  \"token\": {\n    \"access_token\": \"SECRET-MARKER-BARE-HEX\",\n    \"expiry\": 1767628550809\n  }\n}\n"
        let bareHex = Data(prettyJSON.utf8).map { String(format: "%02x", $0) }.joined()
        let auth = try reader(keychainRunner: { _, _ in (0, Data(bareHex.utf8)) }).readGeminiAuth()
        XCTAssertEqual(auth.accessToken, "SECRET-MARKER-BARE-HEX")
        XCTAssertEqual(auth.source, .antigravity)
        XCTAssertEqual(auth.expiresAt?.timeIntervalSince1970 ?? 0, 1_767_628_550.809, accuracy: 0.001)
    }

    func testReadsHexWrappedGoKeyringBase64AntigravityKeychain() throws {
        let agyJSON = #"{"id_token_email":"user@example.com","token":{"access_token":"SECRET-MARKER-HEX-B64","expiry":"2026-12-09T10:00:00Z"}}"#
        let wrapped = "go-keyring-base64:" + Data(agyJSON.utf8).base64EncodedString() + "\n"
        let bareHex = Data(wrapped.utf8).map { String(format: "%02x", $0) }.joined()
        let auth = try reader(keychainRunner: { _, _ in (0, Data(bareHex.utf8)) }).readGeminiAuth()
        XCTAssertEqual(auth.accessToken, "SECRET-MARKER-HEX-B64")
        XCTAssertEqual(auth.source, .antigravity)
    }

    func testCustomFileURLIgnoresAntigravityAppDataDirEnvironment() throws {
        let envDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: envDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: envDir) }
        let envFile = envDir.appendingPathComponent("antigravity-oauth-token")
        try write(#"{"token":{"access_token":"SECRET-MARKER-ENV","expiry":"2026-12-09T10:00:00Z"}}"#,
                  to: envFile, mode: 0o600)
        let previous = ProcessInfo.processInfo.environment["ANTIGRAVITY_APP_DATA_DIR"]
        setenv("ANTIGRAVITY_APP_DATA_DIR", envDir.path, 1)
        defer {
            if let previous { setenv("ANTIGRAVITY_APP_DATA_DIR", previous, 1) } else { unsetenv("ANTIGRAVITY_APP_DATA_DIR") }
        }
        assertThrows(.notFound)
        XCTAssertEqual(FileGeminiAuthReader.defaultAntigravityURL(environment: ["ANTIGRAVITY_APP_DATA_DIR": envDir.path]), envFile)
    }

    func testUnsupportedAuthTypeInSettingsIsReportedWhenNoOAuthExists() throws {
        try write(#"{"security":{"auth":{"selectedType":"gemini-api-key"}}}"#, to: settingsURL, mode: 0o644)
        assertThrows(.unsupportedAuthType)
    }

    func testLegacyVertexAuthTypeInSettingsIsReportedWhenNoOAuthExists() throws {
        try write(#"{"selectedAuthType":"vertex-ai"}"#, to: settingsURL, mode: 0o644)
        assertThrows(.unsupportedAuthType)
    }

    func testSymlinkIsUnreadable() throws {
        let target = dir.appendingPathComponent("real.json")
        try Fixtures.data("gemini_oauth_creds").write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: authURL, withDestinationURL: target)
        assertThrows(.unreadable)
    }

    func testGroupWritableFileIsUnreadable() throws {
        try write(try Fixtures.data("gemini_oauth_creds"), mode: 0o660)
        assertThrows(.unreadable)
    }

    func testWorldWritableFileIsUnreadable() throws {
        try write(try Fixtures.data("gemini_oauth_creds"), mode: 0o602)
        assertThrows(.unreadable)
    }

    func testLegacyOwnerWritableFileIsReadable() throws {
        try write(try Fixtures.data("gemini_oauth_creds"), mode: 0o644)
        XCTAssertEqual(try reader().readGeminiAuth().accessToken, "SECRET-MARKER-1")
    }

    func testDirectoryIsUnreadable() throws {
        try FileManager.default.createDirectory(at: authURL, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: authURL.path)
        assertThrows(.unreadable)
    }

    func testOversizedFileIsUnreadable() throws {
        let padding = String(repeating: " ", count: 64 * 1024)
        try write(creds() + padding)
        assertThrows(.unreadable)
    }

    func testEmptyFileIsUnreadableAfterRetries() throws {
        try write("")
        assertThrows(.unreadable)
    }

    func testMalformedJSONIsMalformed() throws {
        try write("{")
        assertThrows(.malformed)
    }

    func testTopLevelArrayIsMalformed() throws {
        try write("[]")
        assertThrows(.malformed)
    }

    func testTokenWithLineBreakIsMalformed() throws {
        try write(creds(token: #"SECRET-MARKER-1\r\nX-Injected: 1"#))
        assertThrows(.malformed)
    }

    func testTokenWithControlCharacterIsMalformed() throws {
        try write(creds(token: #"SECRET\u0000MARKER"#))
        assertThrows(.malformed)
    }

    func testEmptyTokenIsMalformed() throws {
        try write(creds(token: ""))
        assertThrows(.malformed)
    }

    func testOverlongTokenIsMalformed() throws {
        try write(creds(token: String(repeating: "A", count: 4097)))
        assertThrows(.malformed)
    }

    func testLongestAllowedTokenIsRead() throws {
        try write(creds(token: String(repeating: "A", count: 4096)))
        XCTAssertEqual(try reader().readGeminiAuth().accessToken.count, 4096)
    }

    func testMissingExpiryIsAllowed() throws {
        try write(creds(expiryMs: nil))
        XCTAssertNil(try reader().readGeminiAuth().expiresAt)
    }

    func testNegativeExpiryIsMalformed() throws {
        try write(creds(expiryMs: -1))
        assertThrows(.malformed)
    }

    func testExpiryInSecondsIsParsed() throws {
        try write(creds(expiryMs: 1_767_628_550))
        XCTAssertEqual(try reader().readGeminiAuth().expiresAt?.timeIntervalSince1970 ?? 0, 1_767_628_550, accuracy: 0.001)
    }

    func testFingerprintSurvivesATokenRefresh() throws {
        try write(creds(token: "SECRET-MARKER-1", idToken: jwt(sub: "user-1")))
        let before = try reader().readGeminiAuth().accountFingerprint
        try write(creds(token: "SECRET-MARKER-2", expiryMs: 1_767_632_150_000, idToken: jwt(sub: "user-1")))
        XCTAssertEqual(try reader().readGeminiAuth().accountFingerprint, before)
    }

    func testFingerprintChangesWithTheAccount() throws {
        try write(creds(token: "SECRET-MARKER-1", idToken: jwt(sub: "user-1")))
        let before = try reader().readGeminiAuth().accountFingerprint
        try write(creds(token: "SECRET-MARKER-1", idToken: jwt(sub: "user-2")))
        XCTAssertNotEqual(try reader().readGeminiAuth().accountFingerprint, before)
    }

    func testFingerprintUsesGoogleAccountsWhenNoIDToken() throws {
        try write(creds(token: "SECRET-MARKER-1", idToken: nil))
        try write(#"{"active":"first@example.com"}"#, to: accountsURL, mode: 0o600)
        let first = try reader().readGeminiAuth().accountFingerprint
        try write(#"{"active":"second@example.com"}"#, to: accountsURL, mode: 0o600)
        let second = try reader().readGeminiAuth().accountFingerprint
        XCTAssertNotEqual(first, second)
    }

    func testFingerprintDoesNotCarryTheTokenOrAccountName() throws {
        try write(try Fixtures.data("gemini_oauth_creds"))
        let auth = try reader().readGeminiAuth()
        XCTAssertFalse(auth.accountFingerprint.contains("SECRET-MARKER"))
        XCTAssertFalse(auth.accountFingerprint.contains("user-placeholder"))
        XCTAssertFalse(auth.accountFingerprint.contains("example.com"))
    }

    func testRefreshTokenIsNeverKept() throws {
        try write(try Fixtures.data("gemini_oauth_creds"))
        let auth = try reader().readGeminiAuth()
        for child in Mirror(reflecting: auth).children {
            XCTAssertFalse("\(child.value)".contains("SECRET-MARKER-REFRESH"), child.label ?? "")
            XCTAssertNotEqual(child.label, "refreshToken")
        }
    }

    func testDescriptionHidesTheToken() throws {
        try write(try Fixtures.data("gemini_oauth_creds"))
        let auth = try reader().readGeminiAuth()
        XCTAssertFalse(String(describing: auth).contains("SECRET-MARKER"))
        XCTAssertFalse(String(reflecting: auth).contains("SECRET-MARKER"))
    }

    func testDefaultURLIsDotGeminiInHome() {
        let url = FileGeminiAuthReader.defaultURL(environment: [:])
        XCTAssertEqual(url.lastPathComponent, "oauth_creds.json")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, ".gemini")
        XCTAssertTrue(url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))
    }

    func testDefaultURLHonorsGeminiCLIHome() {
        XCTAssertEqual(FileGeminiAuthReader.defaultURL(environment: ["GEMINI_CLI_HOME": "/tmp/gemini-test"]).path,
                       "/tmp/gemini-test/.gemini/oauth_creds.json")
    }
}
