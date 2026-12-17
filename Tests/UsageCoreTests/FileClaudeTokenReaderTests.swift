import XCTest
import Foundation
@testable import UsageCore

final class FileClaudeTokenReaderTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var fileURL: URL { dir.appendingPathComponent(".credentials.json") }

    private func reader() -> FileClaudeTokenReader { FileClaudeTokenReader(fileURL: fileURL) }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: fileURL)
        #if os(Windows)
        try WindowsFileACL.restrictToCurrentUser(fileURL)
        #endif
    }

    private func assertThrows(_ expected: TokenReaderError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try reader().readClaudeToken(), file: file, line: line) {
            XCTAssertEqual($0 as? TokenReaderError, expected, file: file, line: line)
        }
    }

    func testReadsTheTokenAndExpiry() throws {
        try write(#"{"claudeAiOauth":{"accessToken":"fake-access","expiresAt":1750000000000,"refreshToken":"fake-refresh"}}"#)
        let token = try reader().readClaudeToken()
        XCTAssertEqual(token.accessToken, "fake-access")
        XCTAssertEqual(token.expiresAt, Date(timeIntervalSince1970: 1_750_000_000))
    }

    func testMissingFileIsNotFound() {
        assertThrows(.notFound)
    }

    func testBadJSONIsMalformed() throws {
        try write("{")
        assertThrows(.malformed)
    }

    func testTopLevelArrayIsMalformed() throws {
        try write("[]")
        assertThrows(.malformed)
    }

    func testOAuthWithoutAccessTokenIsMalformed() throws {
        try write(#"{"claudeAiOauth":{"expiresAt":1750000000000}}"#)
        assertThrows(.malformed)
    }

    func testFileWithoutClaudeAiOauthIsNotFound() throws {
        try write(#"{"mcpOAuth":{}}"#)
        assertThrows(.notFound)
    }

    func testAFileOverTheSizeCapIsMalformedAndLeftAlone() throws {
        let padding = String(repeating: " ", count: FileClaudeTokenReader.maxFileSize)
        let text = #"{"claudeAiOauth":{"accessToken":"fake-access","expiresAt":1}}"# + padding
        try write(text)
        assertThrows(.malformed)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int, text.utf8.count)
    }

    func testAFileJustUnderTheCapIsRead() throws {
        let head = #"{"claudeAiOauth":{"accessToken":"fake-access","expiresAt":1}}"#
        try write(head + String(repeating: " ", count: FileClaudeTokenReader.maxFileSize - head.utf8.count))
        XCTAssertEqual(try reader().readClaudeToken().accessToken, "fake-access")
    }

    func testUnreadablePathIsAccessDenied() throws {
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)
        assertThrows(.accessDenied)
    }

    func testReadingLeavesTheFileUnchanged() throws {
        let text = #"{"claudeAiOauth":{"accessToken":"fake-access","expiresAt":1}}"#
        try write(text)
        _ = try reader().readClaudeToken()
        XCTAssertEqual(try Data(contentsOf: fileURL), Data(text.utf8))
    }

    func testFileWithoutClaudeAiOauthShowsNotLoggedIn() async throws {
        try write(#"{"mcpOAuth":{}}"#)
        let spy = SpyHTTPClient()
        let claude = ClaudeUsageProvider(tokenReader: reader(), httpClient: spy,
                                         baseURL: URL(string: "https://example.invalid")!)
        let outcome = try await claude.fetch()
        XCTAssertEqual(outcome.snapshot.status, .needsSignIn)
        XCTAssertFalse(outcome.requestSent)
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testDefaultURLWithoutConfigDirIsDotClaudeInHome() {
        let url = FileClaudeTokenReader.defaultURL(environment: [:])
        XCTAssertEqual(url.lastPathComponent, ".credentials.json")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, ".claude")
        XCTAssertTrue(url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))
    }

    func testDefaultURLHonorsClaudeConfigDir() {
        let custom = dir.appendingPathComponent("claude config", isDirectory: true)
        let url = FileClaudeTokenReader.defaultURL(environment: ["CLAUDE_CONFIG_DIR": custom.path])
        XCTAssertEqual(url.standardizedFileURL, custom.appendingPathComponent(".credentials.json").standardizedFileURL)
    }

    #if os(Windows)
    private let validFile = #"{"claudeAiOauth":{"accessToken":"fake-access","expiresAt":1}}"#

    func testAPrivateFileWithSystemAndAdministratorsIsRead() throws {
        try write(validFile)
        try WindowsFileACL.restrictToCurrentUser(fileURL, also: [WindowsFileACL.system, WindowsFileACL.administrators])
        XCTAssertEqual(try reader().readClaudeToken().accessToken, "fake-access")
    }

    func testAFileAnotherAccountCanReadIsAccessDenied() throws {
        for others in [WindowsFileACL.everyone, WindowsFileACL.users, WindowsFileACL.authenticatedUsers] {
            try write(validFile)
            try WindowsFileACL.grant(fileURL, others)
            assertThrows(.accessDenied)
        }
    }

    func testInheritedAccessForOthersIsAccessDenied() throws {
        try WindowsFileACL.icacls([dir.path, "/inheritance:r", "/grant:r", "*\(WindowsFileACL.currentUserSID):(OI)(CI)F",
                                   "/grant", "*\(WindowsFileACL.users):(OI)(CI)R"])
        try Data(validFile.utf8).write(to: fileURL)
        assertThrows(.accessDenied)
    }

    func testAFileOwnedByAnotherAccountIsAccessDenied() throws {
        try write(validFile)
        try WindowsFileACL.restrictToCurrentUser(fileURL, also: [WindowsFileACL.administrators])
        guard (try? WindowsFileACL.run("icacls.exe", [fileURL.path, "/setowner", "*\(WindowsFileACL.administrators)"]).status) == 0 else {
            throw XCTSkip("Giving a file to another owner needs admin rights")
        }
        assertThrows(.accessDenied)
    }

    func testASymlinkIsAccessDenied() throws {
        let target = dir.appendingPathComponent("real.json")
        try Data(validFile.utf8).write(to: target)
        try WindowsFileACL.restrictToCurrentUser(target)
        do {
            try FileManager.default.createSymbolicLink(at: fileURL, withDestinationURL: target)
        } catch {
            throw XCTSkip("Creating a file symlink needs Developer Mode or admin rights on Windows")
        }
        assertThrows(.accessDenied)
    }

    func testAJunctionInPlaceOfTheFileIsAccessDenied() throws {
        let target = dir.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let made = try WindowsFileACL.run("cmd.exe", ["/c", "mklink", "/J", WindowsFileACL.nativePath(fileURL), WindowsFileACL.nativePath(target)])
        guard made.status == 0 else { throw XCTSkip("mklink /J failed") }
        assertThrows(.accessDenied)
    }

    func testADeviceIsAccessDenied() {
        XCTAssertThrowsError(try FileClaudeTokenReader(fileURL: URL(fileURLWithPath: #"\\.\NUL"#)).readClaudeToken()) {
            XCTAssertEqual($0 as? TokenReaderError, .accessDenied)
        }
    }

    func testARefusedFileShowsTheSignInFileStatus() async throws {
        try write(validFile)
        try WindowsFileACL.grant(fileURL, WindowsFileACL.everyone)
        let spy = SpyHTTPClient()
        let claude = ClaudeUsageProvider(tokenReader: reader(), httpClient: spy, baseURL: URL(string: "https://example.invalid")!)
        let outcome = try await claude.fetch()
        XCTAssertEqual(outcome.snapshot.status, .keychainDenied)
        XCTAssertTrue(spy.calls.isEmpty)
    }
    #endif
}
