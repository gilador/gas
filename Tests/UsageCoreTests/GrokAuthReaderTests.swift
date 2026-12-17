import XCTest
import Foundation
@testable import UsageCore
#if os(Windows)
import WinSDK
#endif

final class GrokAuthReaderTests: XCTestCase {
    private let entryKey = "https://auth.x.ai::b1a00492-073a-47ea-816f-4c329264a828"
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var authURL: URL { dir.appendingPathComponent("auth.json") }

    private func reader(_ url: URL? = nil) -> FileGrokAuthReader {
        FileGrokAuthReader(fileURL: url ?? authURL, retryDelay: 0)
    }

    private func write(_ data: Data, mode: Int = 0o600) throws {
        try data.write(to: authURL)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: authURL.path)
        #if os(Windows)
        try WindowsFileACL.restrictToCurrentUser(authURL)
        if mode & 0o070 != 0 { try WindowsFileACL.grant(authURL, WindowsFileACL.users) }
        if mode & 0o007 != 0 { try WindowsFileACL.grant(authURL, WindowsFileACL.everyone) }
        #endif
    }

    private func write(_ text: String, mode: Int = 0o600) throws {
        try write(Data(text.utf8), mode: mode)
    }

    private func entry(key: String = "SECRET-MARKER-1", expiresAt: String = "2026-01-05T15:55:50.809713Z",
                       userID: String = "user-placeholder-1") -> String {
        #"{"key":"\#(key)","expires_at":"\#(expiresAt)","user_id":"\#(userID)","refresh_token":"SECRET-MARKER-REFRESH"}"#
    }

    private func assertThrows(_ expected: GrokAuthError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try reader().readGrokAuth(), file: file, line: line) {
            XCTAssertEqual($0 as? GrokAuthError, expected, file: file, line: line)
        }
    }

    func testReadsTheGrokCLIEntry() throws {
        try write(try Fixtures.data("grok_auth"))
        let auth = try reader().readGrokAuth()
        XCTAssertEqual(auth.accessToken, "SECRET-MARKER-1")
        XCTAssertEqual(auth.expiresAt.timeIntervalSince1970,
                       ISO8601DateFormatter().date(from: "2026-01-05T15:55:50Z")!.timeIntervalSince1970 + 0.809713,
                       accuracy: 0.001)
        XCTAssertEqual(auth.accountFingerprint.count, 64)
    }

    func testMissingFileIsNotFound() {
        assertThrows(.notFound)
    }

    func testSymlinkIsUnreadable() throws {
        let target = dir.appendingPathComponent("real.json")
        try Fixtures.data("grok_auth").write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        #if os(Windows)
        try WindowsFileACL.restrictToCurrentUser(target)
        do {
            try FileManager.default.createSymbolicLink(at: authURL, withDestinationURL: target)
        } catch {
            throw XCTSkip("Creating a file symlink needs Developer Mode or admin rights on Windows")
        }
        XCTAssertNoThrow(try reader(target).readGrokAuth())
        #else
        try FileManager.default.createSymbolicLink(at: authURL, withDestinationURL: target)
        #endif
        assertThrows(.unreadable)
    }

    func testGroupReadableFileIsUnreadable() throws {
        try write(try Fixtures.data("grok_auth"), mode: 0o640)
        assertThrows(.unreadable)
    }

    func testWorldReadableFileIsUnreadable() throws {
        try write(try Fixtures.data("grok_auth"), mode: 0o604)
        assertThrows(.unreadable)
    }

    func testDirectoryIsUnreadable() throws {
        try FileManager.default.createDirectory(at: authURL, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: authURL.path)
        assertThrows(.unreadable)
    }

    func testOversizedFileIsUnreadable() throws {
        let padding = String(repeating: " ", count: 64 * 1024)
        try write(#"{"\#(entryKey)":\#(entry())}"# + padding)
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

    func testAnotherIssuerOnlyIsNotFound() throws {
        try write(#"{"https://auth.example.com::b1a00492-073a-47ea-816f-4c329264a828":\#(entry())}"#)
        assertThrows(.notFound)
    }

    func testAnotherClientOnlyIsNotFound() throws {
        try write(#"{"https://auth.x.ai::00000000-0000-4000-8000-000000000000":\#(entry())}"#)
        assertThrows(.notFound)
    }

    func testDuplicateEntryIsAmbiguous() throws {
        try write(#"{"\#(entryKey)":\#(entry()),"\#(entryKey)":\#(entry(userID: "user-placeholder-2"))}"#)
        assertThrows(.ambiguous)
    }

    func testTwoSpellingsOfTheIssuerAreAmbiguous() throws {
        try write(#"{"\#(entryKey)":\#(entry()),"https://auth.x.ai/::b1a00492-073a-47ea-816f-4c329264a828":\#(entry(userID: "user-placeholder-2"))}"#)
        assertThrows(.ambiguous)
    }

    func testOtherEntriesAreIgnored() throws {
        try write(#"{"https://auth.example.com::other":{"anything":[1,2,3]},"\#(entryKey)":\#(entry())}"#)
        XCTAssertEqual(try reader().readGrokAuth().accessToken, "SECRET-MARKER-1")
    }

    func testKeyWithLineBreakIsMalformed() throws {
        try write(#"{"\#(entryKey)":\#(entry(key: #"SECRET-MARKER-1\r\nX-Injected: 1"#))}"#)
        assertThrows(.malformed)
    }

    func testKeyWithControlCharacterIsMalformed() throws {
        try write(#"{"\#(entryKey)":\#(entry(key: #"SECRET\u0000MARKER"#))}"#)
        assertThrows(.malformed)
    }

    func testEmptyKeyIsMalformed() throws {
        try write(#"{"\#(entryKey)":\#(entry(key: ""))}"#)
        assertThrows(.malformed)
    }

    func testOverlongKeyIsMalformed() throws {
        try write(#"{"\#(entryKey)":\#(entry(key: String(repeating: "A", count: 4097)))}"#)
        assertThrows(.malformed)
    }

    func testLongestAllowedKeyIsRead() throws {
        try write(#"{"\#(entryKey)":\#(entry(key: String(repeating: "A", count: 4096)))}"#)
        XCTAssertEqual(try reader().readGrokAuth().accessToken.count, 4096)
    }

    func testMissingExpiryIsMalformed() throws {
        try write(#"{"\#(entryKey)":{"key":"SECRET-MARKER-1","user_id":"user-placeholder-1"}}"#)
        assertThrows(.malformed)
    }

    func testBadExpiryIsMalformed() throws {
        try write(#"{"\#(entryKey)":\#(entry(expiresAt: "next tuesday"))}"#)
        assertThrows(.malformed)
    }

    func testExpiryWithoutFractionIsRead() throws {
        try write(#"{"\#(entryKey)":\#(entry(expiresAt: "2026-01-05T15:55:50Z"))}"#)
        XCTAssertEqual(try reader().readGrokAuth().expiresAt, ISO8601DateFormatter().date(from: "2026-01-05T15:55:50Z"))
    }

    func testFingerprintSurvivesATokenRefresh() throws {
        try write(#"{"\#(entryKey)":\#(entry())}"#)
        let before = try reader().readGrokAuth().accountFingerprint
        try write(#"{"\#(entryKey)":\#(entry(key: "SECRET-MARKER-2", expiresAt: "2026-01-05T21:55:50.000001Z"))}"#)
        XCTAssertEqual(try reader().readGrokAuth().accountFingerprint, before)
    }

    func testFingerprintChangesWithTheAccount() throws {
        try write(#"{"\#(entryKey)":\#(entry())}"#)
        let before = try reader().readGrokAuth().accountFingerprint
        try write(#"{"\#(entryKey)":\#(entry(userID: "user-placeholder-2"))}"#)
        XCTAssertNotEqual(try reader().readGrokAuth().accountFingerprint, before)
    }

    func testFingerprintDoesNotCarryTheToken() throws {
        try write(try Fixtures.data("grok_auth"))
        let auth = try reader().readGrokAuth()
        XCTAssertFalse(auth.accountFingerprint.contains("SECRET-MARKER"))
        XCTAssertFalse(auth.accountFingerprint.contains("user-placeholder"))
    }

    func testRefreshTokenIsNeverKept() throws {
        try write(try Fixtures.data("grok_auth"))
        let auth = try reader().readGrokAuth()
        for child in Mirror(reflecting: auth).children {
            XCTAssertFalse("\(child.value)".contains("SECRET-MARKER-REFRESH"), child.label ?? "")
            XCTAssertNotEqual(child.label, "refreshToken")
        }
    }

    func testDescriptionHidesTheToken() throws {
        try write(try Fixtures.data("grok_auth"))
        let auth = try reader().readGrokAuth()
        XCTAssertFalse(String(describing: auth).contains("SECRET-MARKER"))
        XCTAssertFalse(String(reflecting: auth).contains("SECRET-MARKER"))
    }

    func testDefaultURLIsDotGrokInHome() {
        let url = FileGrokAuthReader.defaultURL(environment: [:])
        XCTAssertEqual(url.lastPathComponent, "auth.json")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, ".grok")
        XCTAssertTrue(url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))
    }

    func testDefaultURLHonorsGrokHome() {
        XCTAssertEqual(FileGrokAuthReader.defaultURL(environment: ["GROK_HOME": "/tmp/grok-test"]).path,
                       "/tmp/grok-test/auth.json")
    }

    #if os(Windows)
    private func writeSafe(_ others: [String] = []) throws {
        try Fixtures.data("grok_auth").write(to: authURL)
        try WindowsFileACL.restrictToCurrentUser(authURL, also: others)
    }

    func testExplicitOwnerOnlyACLIsRead() throws {
        try writeSafe()
        XCTAssertEqual(try reader().readGrokAuth().accessToken, "SECRET-MARKER-1")
    }

    func testSystemAndAdministratorsAreAllowed() throws {
        try writeSafe([WindowsFileACL.system, WindowsFileACL.administrators])
        XCTAssertEqual(try reader().readGrokAuth().accessToken, "SECRET-MARKER-1")
    }

    func testEveryoneReadableFileIsUnreadable() throws {
        try writeSafe()
        try WindowsFileACL.grant(authURL, WindowsFileACL.everyone)
        assertThrows(.unreadable)
    }

    func testUsersReadableFileIsUnreadable() throws {
        try writeSafe()
        try WindowsFileACL.grant(authURL, WindowsFileACL.users)
        assertThrows(.unreadable)
    }

    func testAuthenticatedUsersReadableFileIsUnreadable() throws {
        try writeSafe()
        try WindowsFileACL.grant(authURL, WindowsFileACL.authenticatedUsers)
        assertThrows(.unreadable)
    }

    func testInheritedAccessForOthersIsUnreadable() throws {
        try WindowsFileACL.icacls([dir.path, "/inheritance:r", "/grant:r", "*\(WindowsFileACL.currentUserSID):(OI)(CI)F",
                                   "/grant", "*\(WindowsFileACL.users):(OI)(CI)R"])
        try Fixtures.data("grok_auth").write(to: authURL)
        assertThrows(.unreadable)
    }

    func testDenyEntriesAreIgnored() throws {
        try writeSafe()
        try WindowsFileACL.deny(authURL, WindowsFileACL.everyone, "(WD)")
        XCTAssertEqual(try reader().readGrokAuth().accessToken, "SECRET-MARKER-1")
    }

    func testNullDACLIsUnreadable() throws {
        try writeSafe()
        XCTAssertTrue(WindowsFileACL.setSecurity(authURL, sddl: "D:NO_ACCESS_CONTROL", information: DACL_SECURITY_INFORMATION))
        assertThrows(.unreadable)
    }

    func testUnknownACETypeIsUnreadable() throws {
        try writeSafe()
        let sddl = "D:P(A;;FA;;;\(WindowsFileACL.currentUserSID))(XA;;FR;;;\(WindowsFileACL.currentUserSID);(Exists WIN://SYSAPPID))"
        guard WindowsFileACL.setSecurity(authURL, sddl: sddl, information: DACL_SECURITY_INFORMATION) else {
            throw XCTSkip("This system does not accept a callback ACE on a file")
        }
        assertThrows(.unreadable)
    }

    func testFileOwnedByAnotherAccountIsUnreadable() throws {
        try writeSafe([WindowsFileACL.administrators])
        guard (try? WindowsFileACL.run("icacls.exe", [authURL.path, "/setowner", "*\(WindowsFileACL.administrators)"]).status) == 0 else {
            throw XCTSkip("Giving a file to another owner needs admin rights")
        }
        assertThrows(.unreadable)
    }

    func testHardLinkToAnUnsafeFileIsUnreadable() throws {
        let target = dir.appendingPathComponent("real.json")
        try Fixtures.data("grok_auth").write(to: target)
        try WindowsFileACL.restrictToCurrentUser(target)
        try WindowsFileACL.grant(target, WindowsFileACL.everyone)
        let made = try WindowsFileACL.run("cmd.exe", ["/c", "mklink", "/H", WindowsFileACL.nativePath(authURL), WindowsFileACL.nativePath(target)])
        guard made.status == 0 else { throw XCTSkip("mklink /H failed") }
        assertThrows(.unreadable)
    }

    func testJunctionInPlaceOfTheFileIsUnreadable() throws {
        let target = dir.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let made = try WindowsFileACL.run("cmd.exe", ["/c", "mklink", "/J", WindowsFileACL.nativePath(authURL), WindowsFileACL.nativePath(target)])
        guard made.status == 0 else { throw XCTSkip("mklink /J failed") }
        assertThrows(.unreadable)
    }

    func testJunctionInPlaceOfTheFolderIsFollowedAndTheFileStillChecked() throws {
        let real = dir.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: false)
        let link = dir.appendingPathComponent("link", isDirectory: true)
        let made = try WindowsFileACL.run("cmd.exe", ["/c", "mklink", "/J", WindowsFileACL.nativePath(link), WindowsFileACL.nativePath(real)])
        guard made.status == 0 else { throw XCTSkip("mklink /J failed") }
        let file = real.appendingPathComponent("auth.json")
        try Fixtures.data("grok_auth").write(to: file)
        try WindowsFileACL.restrictToCurrentUser(file)
        XCTAssertEqual(try reader(link.appendingPathComponent("auth.json")).readGrokAuth().accessToken, "SECRET-MARKER-1")
        try WindowsFileACL.grant(file, WindowsFileACL.everyone)
        XCTAssertThrowsError(try reader(link.appendingPathComponent("auth.json")).readGrokAuth()) {
            XCTAssertEqual($0 as? GrokAuthError, .unreadable)
        }
    }

    func testDeviceIsUnreadable() {
        XCTAssertThrowsError(try reader(URL(fileURLWithPath: #"\\.\NUL"#)).readGrokAuth()) {
            XCTAssertEqual($0 as? GrokAuthError, .unreadable)
        }
    }

    func testFileLockedByAnotherWriterIsUnreadable() throws {
        try writeSafe()
        let handle = authURL.path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, GENERIC_READ | DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return XCTFail("could not lock the file") }
        defer { CloseHandle(handle) }
        assertThrows(.unreadable)
    }
    #endif
}
