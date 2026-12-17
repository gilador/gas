import XCTest
import Foundation
@testable import UsageCore

final class FileCodexAuthReaderTests: XCTestCase {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url)
        #if os(Windows)
        try WindowsFileACL.restrictToCurrentUser(url)
        #endif
    }

    private func assertThrows(_ expected: TokenReaderError, _ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try FileCodexAuthReader(fileURL: url).readCodexAuth(), file: file, line: line) {
            XCTAssertEqual($0 as? TokenReaderError, expected, file: file, line: line)
        }
    }

    func testMissingFileThrowsNotFound() throws {
        let reader = FileCodexAuthReader(fileURL: try tempDir().appendingPathComponent("auth.json"))
        XCTAssertThrowsError(try reader.readCodexAuth()) {
            XCTAssertEqual($0 as? TokenReaderError, .notFound)
        }
    }

    func testReadsValidFile() throws {
        let url = try tempDir().appendingPathComponent("auth.json")
        try write(Fixtures.data("codex_auth"), to: url)
        let auth = try FileCodexAuthReader(fileURL: url).readCodexAuth()
        XCTAssertEqual(auth.accessToken, "fake.access.token")
    }

    func testBadFileThrowsMalformed() throws {
        let url = try tempDir().appendingPathComponent("auth.json")
        try write("{".data(using: .utf8)!, to: url)
        XCTAssertThrowsError(try FileCodexAuthReader(fileURL: url).readCodexAuth()) {
            XCTAssertEqual($0 as? TokenReaderError, .malformed)
        }
    }

    func testDefaultURLWithoutCodexHomeIsDotCodexInHome() {
        let url = FileCodexAuthReader.defaultURL(environment: [:])
        XCTAssertEqual(url.lastPathComponent, "auth.json")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, ".codex")
        XCTAssertTrue(url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))
    }

    func testDefaultURLHonorsCodexHome() {
        let url = FileCodexAuthReader.defaultURL(environment: ["CODEX_HOME": "/tmp/codex-home"])
        XCTAssertEqual(url.path, "/tmp/codex-home/auth.json")
    }

    #if os(Windows)
    func testAPrivateFileWithSystemAndAdministratorsIsRead() throws {
        let url = try tempDir().appendingPathComponent("auth.json")
        try write(Fixtures.data("codex_auth"), to: url)
        try WindowsFileACL.restrictToCurrentUser(url, also: [WindowsFileACL.system, WindowsFileACL.administrators])
        XCTAssertEqual(try FileCodexAuthReader(fileURL: url).readCodexAuth().accessToken, "fake.access.token")
    }

    func testAFileAnotherAccountCanReadIsAccessDenied() throws {
        let url = try tempDir().appendingPathComponent("auth.json")
        for others in [WindowsFileACL.everyone, WindowsFileACL.users, WindowsFileACL.authenticatedUsers] {
            try write(Fixtures.data("codex_auth"), to: url)
            try WindowsFileACL.grant(url, others)
            assertThrows(.accessDenied, url)
        }
    }

    func testAFileOwnedByAnotherAccountIsAccessDenied() throws {
        let url = try tempDir().appendingPathComponent("auth.json")
        try write(Fixtures.data("codex_auth"), to: url)
        try WindowsFileACL.restrictToCurrentUser(url, also: [WindowsFileACL.administrators])
        guard (try? WindowsFileACL.run("icacls.exe", [url.path, "/setowner", "*\(WindowsFileACL.administrators)"]).status) == 0 else {
            throw XCTSkip("Giving a file to another owner needs admin rights")
        }
        assertThrows(.accessDenied, url)
    }

    func testAFileOverTheSizeCapIsMalformed() throws {
        let url = try tempDir().appendingPathComponent("auth.json")
        var data = try Fixtures.data("codex_auth")
        data.append(Data(repeating: 0x20, count: FileCodexAuthReader.maxFileSize))
        try write(data, to: url)
        assertThrows(.malformed, url)
    }

    func testAFileJustUnderTheCapIsRead() throws {
        let url = try tempDir().appendingPathComponent("auth.json")
        var data = try Fixtures.data("codex_auth")
        data.append(Data(repeating: 0x20, count: FileCodexAuthReader.maxFileSize - data.count))
        try write(data, to: url)
        XCTAssertEqual(try FileCodexAuthReader(fileURL: url).readCodexAuth().accessToken, "fake.access.token")
    }

    func testADirectoryIsAccessDenied() throws {
        let url = try tempDir().appendingPathComponent("auth.json")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        assertThrows(.accessDenied, url)
    }

    func testASymlinkIsAccessDenied() throws {
        let dir = try tempDir()
        let target = dir.appendingPathComponent("real.json")
        try write(Fixtures.data("codex_auth"), to: target)
        let url = dir.appendingPathComponent("auth.json")
        do {
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        } catch {
            throw XCTSkip("Creating a file symlink needs Developer Mode or admin rights on Windows")
        }
        assertThrows(.accessDenied, url)
    }

    func testAJunctionInPlaceOfTheFileIsAccessDenied() throws {
        let dir = try tempDir()
        let target = dir.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let url = dir.appendingPathComponent("auth.json")
        let made = try WindowsFileACL.run("cmd.exe", ["/c", "mklink", "/J", WindowsFileACL.nativePath(url), WindowsFileACL.nativePath(target)])
        guard made.status == 0 else { throw XCTSkip("mklink /J failed") }
        assertThrows(.accessDenied, url)
    }

    func testADeviceIsAccessDenied() {
        assertThrows(.accessDenied, URL(fileURLWithPath: #"\\.\NUL"#))
    }

    func testARefusedFileShowsTheCantReadStatus() async throws {
        let url = try tempDir().appendingPathComponent("auth.json")
        try write(Fixtures.data("codex_auth"), to: url)
        try WindowsFileACL.grant(url, WindowsFileACL.everyone)
        let spy = SpyHTTPClient()
        let provider = OpenAIUsageProvider(authReader: FileCodexAuthReader(fileURL: url), httpClient: spy,
                                           baseURL: URL(string: "https://example.invalid")!)
        let outcome = try await provider.fetch()
        XCTAssertEqual(outcome.snapshot.status, .error(message: "Can't read Codex credentials"))
        XCTAssertTrue(spy.calls.isEmpty)
    }
    #endif
}
