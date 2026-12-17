import XCTest
@testable import UsageCore

final class UpdateDownloaderTests: XCTestCase {
    private let release = ReleaseInfo(
        version: AppVersion("1.0.24")!,
        pageURL: URL(string: "https://github.com/gilador/gas/releases/tag/v1.0.24")!,
        pkgURL: URL(string: "https://github.com/gilador/gas/releases/download/v1.0.24/gas-1.0.24.pkg")!,
        checksumURL: URL(string: "https://github.com/gilador/gas/releases/download/v1.0.24/gas-1.0.24.pkg.sha256")!)
    private let pkg = Data("installer bytes".utf8)

    private let digest = "e34210a6de4f653edf588301431c3d69a633638cbf587345cc50a7fed9f38f4c"

    private func downloader(pkg: Data?, checksum: String?) -> (UpdateDownloader, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let release = release
        let downloader = UpdateDownloader(directory: directory, platform: .macOS) { url in
            if url == release.pkgURL, let pkg { return pkg }
            if url == release.checksumURL, let checksum { return Data(checksum.utf8) }
            throw URLError(.fileDoesNotExist)
        }
        return (downloader, directory)
    }

    func testAMatchingChecksumSavesThePkg() async throws {
        let (downloader, directory) = downloader(pkg: pkg, checksum: "\(digest)  gas-1.0.24.pkg\n")
        let file = try await downloader.download(release)
        XCTAssertEqual(file, directory.appendingPathComponent("gas-1.0.24.pkg"))
        XCTAssertEqual(try Data(contentsOf: file), pkg)
    }

    func testAMismatchThrowsAndSavesNothing() async {
        let (downloader, directory) = downloader(pkg: Data("tampered".utf8), checksum: "\(digest)  gas-1.0.24.pkg\n")
        do {
            _ = try await downloader.download(release)
            XCTFail("expected a checksum mismatch")
        } catch {
            XCTAssertEqual(error as? UpdateDownloadError, .checksumMismatch)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("gas-1.0.24.pkg").path))
    }

    func testAFailedChecksumDownloadIsADownloadError() async {
        let (downloader, _) = downloader(pkg: pkg, checksum: nil)
        do {
            _ = try await downloader.download(release)
            XCTFail("expected a download error")
        } catch {
            guard case .download = error as? UpdateDownloadError else { return XCTFail("got \(error)") }
        }
    }

    func testABadChecksumFileThrows() async {
        let (downloader, _) = downloader(pkg: pkg, checksum: "hello")
        do {
            _ = try await downloader.download(release)
            XCTFail("expected a missing checksum")
        } catch {
            XCTAssertEqual(error as? UpdateDownloadError, .checksumMissing)
        }
    }

    func testAFailedPkgDownloadThrows() async {
        let (downloader, _) = downloader(pkg: nil, checksum: "\(digest)  gas-1.0.24.pkg\n")
        do {
            _ = try await downloader.download(release)
            XCTFail("expected a download error")
        } catch {
            guard case .download = error as? UpdateDownloadError else { return XCTFail("got \(error)") }
        }
    }

    func testTheChecksumParserAcceptsUppercaseCRLFAndTheBinaryMarker() {
        let text = "\(digest.uppercased()) *gas-1.0.24.pkg\r\n"
        XCTAssertEqual(UpdateDownloader.parseChecksum(Data(text.utf8), fileName: "gas-1.0.24.pkg"), digest)
        XCTAssertEqual(UpdateDownloader.parseChecksum(Data("\(digest)  gas-1.0.24.pkg".utf8), fileName: "gas-1.0.24.pkg"), digest)
    }

    func testTheVerifiedDownloadAlsoReturnsTheDigestItMatched() async throws {
        let (downloader, directory) = downloader(pkg: pkg, checksum: "\(digest.uppercased())  gas-1.0.24.pkg\n")
        let verified = try await downloader.downloadVerified(release)
        XCTAssertEqual(verified.file, directory.appendingPathComponent("gas-1.0.24.pkg"))
        XCTAssertEqual(verified.sha256, digest)
        XCTAssertTrue(UpdateDownloader.fileMatches(verified.file, sha256: digest))
    }

    func testFileMatchesFailsForAChangedOrMissingFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertFalse(UpdateDownloader.fileMatches(file, sha256: digest))
        try Data("tampered".utf8).write(to: file)
        XCTAssertFalse(UpdateDownloader.fileMatches(file, sha256: digest))
        try pkg.write(to: file)
        XCTAssertTrue(UpdateDownloader.fileMatches(file, sha256: digest.uppercased()))
    }

    private func evilRelease(_ ending: String) -> ReleaseInfo {
        let base = "https://github.com/gilador/gas/releases/download/v1.0.24/"
        return ReleaseInfo(version: AppVersion("1.0.24")!, pageURL: release.pageURL,
                           pkgURL: URL(string: base + ending)!, checksumURL: URL(string: base + ending + ".sha256")!)
    }

    func testTheSavedFileNameNeverComesFromTheURL() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let directory = root.appendingPathComponent("a/b/updates", isDirectory: true)
        for ending in ["..%2F..%2Fevil.pkg", "..%2f..%2fgas-1.0.24.pkg", "..%5C..%5Cgas-1.0.24.pkg", "evil.pkg", "x/../gas-1.0.24.pkg"] {
            let evil = evilRelease(ending)
            let name = evil.pkgURL.lastPathComponent
            let downloader = UpdateDownloader(directory: directory, platform: .macOS) { url in
                if url == evil.pkgURL { return self.pkg }
                if url == evil.checksumURL { return Data("\(self.digest)  \(name)\n".utf8) }
                throw URLError(.fileDoesNotExist)
            }
            do {
                _ = try await downloader.download(evil)
                XCTFail("expected \(ending) to be refused")
            } catch {
                guard case .download = error as? UpdateDownloadError else { return XCTFail("got \(error) for \(ending)") }
            }
        }
        let written = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { $0 as? URL } ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        XCTAssertEqual(written, [])
    }

    func testTheSavedFileIsTheExpectedAssetNameForEachSystem() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let base = "https://github.com/gilador/gas/releases/download/v1.0.24/"
        let windows = ReleaseInfo(version: AppVersion("1.0.24")!, pageURL: release.pageURL,
                                  pkgURL: URL(string: base + "gas-1.0.24-windows-x64.exe")!,
                                  checksumURL: URL(string: base + "gas-1.0.24-windows-x64.exe.sha256")!)
        let pkg = pkg
        let digest = digest
        let downloader = UpdateDownloader(directory: directory, platform: .windows) { url in
            if url == windows.pkgURL { return pkg }
            if url == windows.checksumURL { return Data("\(digest)  gas-1.0.24-windows-x64.exe\n".utf8) }
            throw URLError(.fileDoesNotExist)
        }
        let file = try await downloader.download(windows)
        XCTAssertEqual(file, directory.appendingPathComponent("gas-1.0.24-windows-x64.exe"))
        do {
            _ = try await UpdateDownloader(directory: directory, platform: .windows) { _ in pkg }.download(release)
            XCTFail("a Mac pkg is not the Windows installer")
        } catch {
            guard case .download = error as? UpdateDownloadError else { return XCTFail("got \(error)") }
        }
    }

    func testAChecksumWithoutAFileNameIsRejected() {
        XCTAssertNil(UpdateDownloader.parseChecksum(Data(digest.utf8), fileName: "gas-1.0.24.pkg"))
        XCTAssertNil(UpdateDownloader.parseChecksum(Data("\(digest)\n".utf8), fileName: "gas-1.0.24.pkg"))
        XCTAssertNil(UpdateDownloader.parseChecksum(Data("\(digest)  \n".utf8), fileName: "gas-1.0.24.pkg"))
    }

    func testAChecksumForAnotherFileIsRejected() {
        let text = "\(digest)  gas-1.0.23.pkg\n"
        XCTAssertNil(UpdateDownloader.parseChecksum(Data(text.utf8), fileName: "gas-1.0.24.pkg"))
    }
}
