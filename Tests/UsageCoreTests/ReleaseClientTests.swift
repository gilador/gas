import XCTest
@testable import UsageCore

final class ReleaseClientTests: XCTestCase {
    private func release(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixtures.data("github_release")) as? [String: Any])
        change(&json)
        return try JSONSerialization.data(withJSONObject: json)
    }

    private func setAsset(_ name: String, url: String?, in json: inout [String: Any]) {
        var assets = json["assets"] as? [[String: Any]] ?? []
        assets.removeAll { $0["name"] as? String == name }
        if let url { assets.append(["name": name, "browser_download_url": url]) }
        json["assets"] = assets
    }

    func testParsesTheLatestRelease() throws {
        let info = try ReleaseClient.parse(release(), platform: .macOS)
        XCTAssertEqual(info.version, AppVersion("1.0.24"))
        XCTAssertEqual(info.pageURL.absoluteString, "https://github.com/gilador/gas/releases/tag/v1.0.24")
        XCTAssertEqual(info.pkgURL.absoluteString, "https://github.com/gilador/gas/releases/download/v1.0.24/gas-1.0.24.pkg")
        XCTAssertEqual(info.checksumURL.absoluteString, "https://github.com/gilador/gas/releases/download/v1.0.24/gas-1.0.24.pkg.sha256")
    }

    func testDraftsAndPrereleasesAreIgnored() throws {
        XCTAssertThrowsError(try ReleaseClient.parse(release { $0["draft"] = true }, platform: .macOS)) {
            XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
        }
        XCTAssertThrowsError(try ReleaseClient.parse(release { $0["prerelease"] = true }, platform: .macOS)) {
            XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
        }
    }

    func testAReleaseWithoutAChecksumIsUnusable() throws {
        let data = try release { self.setAsset("gas-1.0.24.pkg.sha256", url: nil, in: &$0) }
        XCTAssertThrowsError(try ReleaseClient.parse(data, platform: .macOS)) {
            XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
        }
    }

    func testRejectsDownloadsFromOtherReposOrPlainHTTP() throws {
        for url in ["https://github.com/someone/gas/releases/download/v1.0.24/gas-1.0.24.pkg",
                    "http://github.com/gilador/gas/releases/download/v1.0.24/gas-1.0.24.pkg"] {
            let data = try release { self.setAsset("gas-1.0.24.pkg", url: url, in: &$0) }
            XCTAssertThrowsError(try ReleaseClient.parse(data, platform: .macOS), url) {
                XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
            }
        }
    }

    func testATagThatIsNotAVersionIsUnusable() throws {
        for tag in ["nightly", "v1.0.25-beta"] {
            XCTAssertThrowsError(try ReleaseClient.parse(release { $0["tag_name"] = tag }, platform: .macOS), tag) {
                XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
            }
        }
    }

    func testBadJSONIsUnreadable() {
        XCTAssertThrowsError(try ReleaseClient.parse(Data("not json".utf8), platform: .macOS)) {
            XCTAssertEqual($0 as? ReleaseCheckError, .unreadable)
        }
    }

    func testLatestSendsTheHeadersAndReturnsTheRelease() async throws {
        let spy = SpyHTTPClient(data: try Fixtures.data("github_release"), statusCode: 200)
        let info = try await ReleaseClient(httpClient: spy, appVersion: "1.0.23", platform: .macOS).latest()
        XCTAssertEqual(info.version, AppVersion("1.0.24"))
        XCTAssertEqual(spy.calls.first?.url, ReleaseClient.latestURL)
        XCTAssertEqual(spy.calls.first?.headers["Accept"], "application/vnd.github+json")
        XCTAssertEqual(spy.calls.first?.headers["User-Agent"], "gas/1.0.23")
    }

    private let download = "https://github.com/gilador/gas/releases/download/v1.0.24/"

    private func windowsRelease(macAssets: Bool = true) throws -> Data {
        try release {
            if !macAssets { $0["assets"] = [] }
            self.setAsset("gas-1.0.24-windows-x64.exe", url: self.download + "gas-1.0.24-windows-x64.exe", in: &$0)
            self.setAsset("gas-1.0.24-windows-x64.exe.sha256", url: self.download + "gas-1.0.24-windows-x64.exe.sha256", in: &$0)
        }
    }

    func testWindowsPicksTheInstallerAndItsChecksum() throws {
        let info = try ReleaseClient.parse(windowsRelease(macAssets: false), platform: .windows)
        XCTAssertEqual(info.version, AppVersion("1.0.24"))
        XCTAssertEqual(info.pageURL.absoluteString, "https://github.com/gilador/gas/releases/tag/v1.0.24")
        XCTAssertEqual(info.pkgURL.absoluteString, download + "gas-1.0.24-windows-x64.exe")
        XCTAssertEqual(info.checksumURL.absoluteString, download + "gas-1.0.24-windows-x64.exe.sha256")
    }

    func testEachSystemPicksItsOwnAssetFromAReleaseWithBoth() throws {
        let data = try windowsRelease()
        XCTAssertEqual(try ReleaseClient.parse(data, platform: .macOS).pkgURL.lastPathComponent, "gas-1.0.24.pkg")
        XCTAssertEqual(try ReleaseClient.parse(data, platform: .windows).pkgURL.lastPathComponent, "gas-1.0.24-windows-x64.exe")
    }

    func testAMacOnlyReleaseIsUnusableOnWindows() throws {
        XCTAssertThrowsError(try ReleaseClient.parse(release(), platform: .windows)) {
            XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
        }
    }

    func testAWindowsOnlyReleaseIsUnusableOnMacOS() throws {
        XCTAssertThrowsError(try ReleaseClient.parse(windowsRelease(macAssets: false), platform: .macOS)) {
            XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
        }
    }

    func testAWindowsReleaseWithoutAChecksumIsUnusable() throws {
        let data = try windowsRelease(macAssets: false)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        setAsset("gas-1.0.24-windows-x64.exe.sha256", url: nil, in: &json)
        XCTAssertThrowsError(try ReleaseClient.parse(JSONSerialization.data(withJSONObject: json), platform: .windows)) {
            XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
        }
    }

    func testWindowsRejectsInstallersFromOtherRepos() throws {
        let data = try release {
            $0["assets"] = []
            self.setAsset("gas-1.0.24-windows-x64.exe", url: "https://github.com/someone/gas/releases/download/v1.0.24/gas-1.0.24-windows-x64.exe", in: &$0)
            self.setAsset("gas-1.0.24-windows-x64.exe.sha256", url: self.download + "gas-1.0.24-windows-x64.exe.sha256", in: &$0)
        }
        XCTAssertThrowsError(try ReleaseClient.parse(data, platform: .windows)) {
            XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
        }
    }

    func testTheDownloadURLMustEndInTheExpectedAssetName() throws {
        let endings = ["..%2F..%2Fevil.exe", "..%2f..%2f{name}", "%2E%2E%5C{name}", "..%5C{name}", "other.exe",
                       "{name}%00", "x/../{name}", "../{name}", "{name}/", "{name}/..", "%7Bname%7D"]
        for platform in [ReleasePlatform.macOS, .windows] {
            let name = platform.installerName(AppVersion("1.0.24")!)
            for ending in endings {
                let tail = ending.replacingOccurrences(of: "{name}", with: name)
                for asset in [name, name + ".sha256"] {
                    let url = download + (asset == name ? tail : tail + ".sha256")
                    let data = try release {
                        $0["assets"] = []
                        for other in [name, name + ".sha256"] where other != asset {
                            self.setAsset(other, url: self.download + other, in: &$0)
                        }
                        self.setAsset(asset, url: url, in: &$0)
                    }
                    XCTAssertThrowsError(try ReleaseClient.parse(data, platform: platform), url) {
                        XCTAssertEqual($0 as? ReleaseCheckError, .noUsableRelease)
                    }
                }
            }
        }
    }

    func testTheDefaultPlatformIsTheRunningSystem() {
        #if os(Windows)
        XCTAssertEqual(ReleasePlatform.current, .windows)
        #else
        XCTAssertEqual(ReleasePlatform.current, .macOS)
        #endif
    }

    func testLatestUsesThePlatformItWasGiven() async throws {
        let spy = SpyHTTPClient(data: try windowsRelease(), statusCode: 200)
        let info = try await ReleaseClient(httpClient: spy, appVersion: "1.0.23", platform: .windows).latest()
        XCTAssertEqual(info.pkgURL.lastPathComponent, "gas-1.0.24-windows-x64.exe")
    }

    func testTheDownloadPrefixIsTheReposReleaseDownloads() {
        XCTAssertEqual(ReleaseClient.downloadPrefix, "https://github.com/gilador/gas/releases/download/")
        let made = ReleaseInfo(version: AppVersion("1.0.24")!, pageURL: URL(string: "https://github.com/gilador/gas/releases")!,
                               pkgURL: URL(string: download + "gas-1.0.24-windows-x64.exe")!,
                               checksumURL: URL(string: download + "gas-1.0.24-windows-x64.exe.sha256")!)
        XCTAssertEqual(made.version, AppVersion("1.0.24"))
    }

    func testLatestMapsHTTPErrors() async {
        for status in [403, 404] {
            do {
                _ = try await ReleaseClient(httpClient: SpyHTTPClient(statusCode: status), appVersion: "1.0.23").latest()
                XCTFail("expected an error for \(status)")
            } catch {
                XCTAssertEqual(error as? ReleaseCheckError, .http(status))
            }
        }
    }

    private let now = Date(timeIntervalSince1970: 1_798_212_600)

    private func failure(_ status: Int, _ headers: [String: String]) async -> ReleaseCheckError? {
        let spy = SpyHTTPClient(statusCode: status, responseHeaders: headers)
        do {
            _ = try await ReleaseClient(httpClient: spy, appVersion: "1.0.23").latest(now: now)
            return nil
        } catch {
            return error as? ReleaseCheckError
        }
    }

    func testAUsedUpLimitSaysWhenItResets() async {
        for status in [403, 429] {
            let error = await failure(status, ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1798212943"])
            XCTAssertEqual(error, .busy(until: Date(timeIntervalSince1970: 1_798_212_943)), "\(status)")
        }
    }

    func testARetryAfterSaysWhenToTryAgain() async {
        let error = await failure(403, ["Retry-After": "120", "X-RateLimit-Remaining": "41", "X-RateLimit-Reset": "1798215000"])
        XCTAssertEqual(error, .busy(until: now.addingTimeInterval(120)))
    }

    func testATimeThatMakesNoSenseIsLeftOut() async {
        for reset in ["1798212599", "1798219800", "-1", "soon", "99999999999999999999", ""] {
            let error = await failure(403, ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": reset])
            XCTAssertEqual(error, .busy(until: nil), reset)
        }
        let long = await failure(429, ["Retry-After": "999999"])
        XCTAssertEqual(long, .busy(until: nil))
        let bare = await failure(429, [:])
        XCTAssertEqual(bare, .busy(until: nil))
    }

    func testAnotherRefusalIsNotCalledBusy() async {
        let forbidden = await failure(403, ["X-RateLimit-Remaining": "41", "X-RateLimit-Reset": "1798212943"])
        XCTAssertEqual(forbidden, .http(403))
        let missing = await failure(404, ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1798212943"])
        XCTAssertEqual(missing, .http(404))
    }

    func testTheBusyTextRoundsUpToTheNextMinute() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func text(_ seconds: TimeInterval?) -> String {
            ReleaseCheckError.busyText(until: seconds.map { Date(timeIntervalSince1970: 1_798_156_800 + $0) }, calendar: calendar)
        }
        XCTAssertEqual(text(17 * 3600 + 35 * 60 + 43), "GitHub is busy, try again at 5:36pm")
        XCTAssertEqual(text(17 * 3600 + 36 * 60), "GitHub is busy, try again at 5:36pm")
        XCTAssertEqual(text(23 * 3600 + 59 * 60 + 1), "GitHub is busy, try again at 12am")
        XCTAssertEqual(text(nil), "GitHub is busy, try again later")
    }
}
