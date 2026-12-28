import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import UsageCore

/// Answers by address, and refuses every other one with 500.
private final class ReleaseSite: UsageHTTPClient, @unchecked Sendable {
    struct Answer {
        var status = 200
        var headers: [String: String] = [:]
        var data = Data()
        var error: URLError?
    }

    private let lock = NSLock()
    private var _calls: [URL] = []
    private var _agents: Set<String> = []
    private let answers: [String: Answer]

    init(_ answers: [String: Answer]) { self.answers = answers }

    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls.map(\.absoluteString) }
    var agents: Set<String> { lock.lock(); defer { lock.unlock() }; return _agents }

    private func record(_ url: URL, _ headers: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        _calls.append(url)
        _agents.insert(headers["User-Agent"] ?? "")
    }

    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        record(url, headers)
        let answer = answers[url.absoluteString] ?? Answer(status: 500)
        if let error = answer.error { throw error }
        return (answer.data, HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!)
    }

    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.unsupportedURL)
    }
}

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
        XCTAssertEqual(spy.calls.map(\.url), [ReleaseClient.latestPageURL, ReleaseClient.latestURL])
        XCTAssertEqual(spy.calls.last?.headers["Accept"], "application/vnd.github+json")
        XCTAssertEqual(spy.calls.map { $0.headers["User-Agent"] }, ["gas/1.0.23", "gas/1.0.23"])
    }

    private let page = "https://github.com/gilador/gas/releases/latest"
    private let api = "https://api.github.com/repos/gilador/gas/releases/latest"
    private let tag = "https://github.com/gilador/gas/releases/tag/v1.0.24"
    private let asset = ReleaseSite.Answer(status: 302, headers: ["Location": "https://release-assets.githubusercontent.com/x"])

    private func redirect(_ location: String, status: Int = 302) -> ReleaseSite.Answer {
        .init(status: status, headers: ["Location": location])
    }

    private func latest(_ site: ReleaseSite, installed: String = "1.0.23", platform: ReleasePlatform = .macOS) async throws -> ReleaseInfo {
        try await ReleaseClient(httpClient: site, appVersion: installed, platform: platform).latest()
    }

    func testThePageGivesANewerReleaseWithoutTheAPI() async throws {
        for platform in [ReleasePlatform.macOS, .windows] {
            let installer = download + platform.installerName(AppVersion("1.0.24")!)
            let site = ReleaseSite([page: redirect(tag), installer + ".sha256": asset])
            let info = try await latest(site, platform: platform)
            XCTAssertEqual(info, ReleaseInfo(version: AppVersion("1.0.24")!, pageURL: URL(string: tag)!,
                                             pkgURL: URL(string: installer)!, checksumURL: URL(string: installer + ".sha256")!))
            XCTAssertEqual(site.calls, [page, installer + ".sha256"])
            XCTAssertEqual(site.agents, ["gas/1.0.23"])
        }
    }

    func testNothingNewerTakesOneRequest() async throws {
        for installed in ["1.0.24", "1.0.25"] {
            let site = ReleaseSite([page: redirect(tag)])
            let info = try await latest(site, installed: installed)
            XCTAssertEqual(info.version, AppVersion("1.0.24"))
            XCTAssertEqual(site.calls, [page], installed)
        }
    }

    func testANewerReleaseWithoutThisSystemsInstallerIsUnusable() async {
        let checksum = download + "gas-1.0.24-windows-x64.exe.sha256"
        let site = ReleaseSite([page: redirect(tag), checksum: .init(status: 404)])
        do {
            _ = try await latest(site, platform: .windows)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ReleaseCheckError, .noUsableRelease)
        }
        XCTAssertEqual(site.calls, [page, checksum])
    }

    func testAnUnexpectedPageAnswerAsksTheAPI() async throws {
        let answers: [ReleaseSite.Answer] = [
            .init(status: 200), .init(status: 302), .init(status: 404), .init(status: 429), .init(status: 503),
            .init(error: URLError(.timedOut)), redirect(tag, status: 200),
            redirect("https://github.com/gilador/gas/releases"),
            redirect("http://github.com/gilador/gas/releases/tag/v1.0.99"),
            redirect("https://github.com/someone/gas/releases/tag/v1.0.99"),
            redirect("https://github.com.example.com/gilador/gas/releases/tag/v1.0.99"),
            redirect("https://github.com/gilador/gas/releases/tag/1.0.99"),
            redirect("https://github.com/gilador/gas/releases/tag/vv1.0.99"),
            redirect("https://github.com/gilador/gas/releases/tag/v1.0.99-beta"),
            redirect("https://github.com/gilador/gas/releases/tag/v1.0.099"),
            redirect("https://github.com/gilador/gas/releases/tag/v1.0.99/../v1.0.98"),
            redirect("https://github.com/gilador/gas/releases/tag/v1.0.99?x=1"),
            redirect("https://github.com/gilador/gas/releases/tag/v1.0.99%20"),
            redirect("https://github.com/gilador/gas/releases/tag/v1.0.99 "),
            redirect("/gilador/gas/releases/tag/v1.0.99")
        ]
        for answer in answers {
            let site = ReleaseSite([page: answer, api: .init(data: try Fixtures.data("github_release"))])
            let info = try await latest(site)
            XCTAssertEqual(info.version, AppVersion("1.0.24"), "\(answer)")
            XCTAssertEqual(site.calls, [page, api], "\(answer)")
        }
    }

    func testAnUnclearInstallerAnswerAsksTheAPI() async throws {
        let checksum = download + "gas-1.0.24.pkg.sha256"
        for answer in [ReleaseSite.Answer(status: 429), .init(status: 503), .init(error: URLError(.networkConnectionLost))] {
            let site = ReleaseSite([page: redirect(tag), checksum: answer, api: .init(data: try Fixtures.data("github_release"))])
            let info = try await latest(site)
            XCTAssertEqual(info.version, AppVersion("1.0.24"))
            XCTAssertEqual(site.calls, [page, checksum, api])
        }
    }

    func testWhenBothFailTheAPIsReasonIsKept() async {
        let site = ReleaseSite([page: .init(status: 503), api: .init(status: 403, headers: ["Retry-After": "120"])])
        do {
            _ = try await ReleaseClient(httpClient: site, appVersion: "1.0.23").latest(now: now)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ReleaseCheckError, .busy(until: now.addingTimeInterval(120)))
        }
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
