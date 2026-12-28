import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ReleaseInfo: Equatable, Sendable {
    public let version: AppVersion
    public let pageURL: URL
    public let pkgURL: URL
    public let checksumURL: URL

    public init(version: AppVersion, pageURL: URL, pkgURL: URL, checksumURL: URL) {
        self.version = version
        self.pageURL = pageURL
        self.pkgURL = pkgURL
        self.checksumURL = checksumURL
    }
}

public enum ReleaseCheckError: Error, Equatable {
    case http(Int)
    /// The request limit is used up; the date is when GitHub says to try again.
    case busy(until: Date?)
    case unreadable
    case noUsableRelease

    public static func busyText(until: Date?, calendar: Calendar = .current) -> String {
        guard let until else { return "GitHub is busy, try again later" }
        let minute = Date(timeIntervalSince1970: (until.timeIntervalSince1970 / 60).rounded(.up) * 60)
        return "GitHub is busy, try again at \(ResetTime.clock(minute, calendar: calendar))"
    }

    static func refusal(_ response: HTTPURLResponse, now: Date) -> ReleaseCheckError {
        let status = response.statusCode
        let usedUp = response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
        let wait = RetryAfter.seconds(from: response, now: now)
        guard status == 429 || status == 403 && (usedUp || wait > 0) else { return .http(status) }
        if wait > 0 { return .busy(until: withinTheHour(wait, now: now)) }
        let reset = usedUp ? response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Int.init) : nil
        return .busy(until: reset.flatMap { withinTheHour(TimeInterval($0) - now.timeIntervalSince1970, now: now) })
    }

    /// GitHub's limit starts again every hour, so any other time is wrong.
    private static func withinTheHour(_ wait: TimeInterval, now: Date) -> Date? {
        wait > 0 && wait <= 3600 ? now.addingTimeInterval(wait) : nil
    }
}

public enum ReleasePlatform: Sendable, Equatable {
    case macOS
    case windows

    public static var current: ReleasePlatform {
        #if os(Windows)
        return .windows
        #else
        return .macOS
        #endif
    }

    public func installerName(_ version: AppVersion) -> String {
        switch self {
        case .macOS: return "gas-\(version).pkg"
        case .windows: return "gas-\(version)-windows-x64.exe"
        }
    }

    /// The URL's last path segment, as sent, must be exactly `name`, so a server never chooses the saved file's name.
    static func url(_ url: URL, endsIn name: String) -> Bool {
        guard isPlainFileName(name), let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.query == nil, components.fragment == nil else { return false }
        let segments = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.last.map(String.init) == name else { return false }
        return !segments.contains { $0 == "." || $0 == ".." || $0.contains("%") }
    }

    static func isPlainFileName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("..") && !name.contains { "/\\%:".contains($0) }
    }
}

public struct ReleaseClient: Sendable {
    public static let latestURL = URL(string: "https://api.github.com/repos/gilador/gas/releases/latest")!
    public static let latestPageURL = URL(string: "https://github.com/gilador/gas/releases/latest")!
    static let pagePrefix = "https://github.com/gilador/gas/"
    public static let downloadPrefix = "https://github.com/gilador/gas/releases/download/"

    private let httpClient: UsageHTTPClient
    private let userAgent: String
    private let installed: AppVersion?
    private let platform: ReleasePlatform

    public init(httpClient: UsageHTTPClient, appVersion: String) {
        self.init(httpClient: httpClient, appVersion: appVersion, platform: .current)
    }

    init(httpClient: UsageHTTPClient, appVersion: String, platform: ReleasePlatform) {
        self.httpClient = httpClient
        self.userAgent = "gas/\(appVersion)"
        self.installed = AppVersion(appVersion)
        self.platform = platform
    }

    public func latest() async throws -> ReleaseInfo {
        try await latest(now: Date())
    }

    /// The page has no hourly limit per network as the API has, so the API is only the backup.
    func latest(now: Date) async throws -> ReleaseInfo {
        if let release = try await latestFromPage() { return release }
        let (data, response) = try await httpClient.get(Self.latestURL, headers: [
            "Accept": "application/vnd.github+json",
            "User-Agent": userAgent
        ])
        guard response.statusCode == 200 else { throw ReleaseCheckError.refusal(response, now: now) }
        return try Self.parse(data, platform: platform)
    }

    /// nil when the page gives no clear answer.
    private func latestFromPage() async throws -> ReleaseInfo? {
        guard let (_, page) = try? await httpClient.get(Self.latestPageURL, headers: ["User-Agent": userAgent]),
              let release = Self.release(redirect: page, platform: platform) else { return nil }
        if let installed, release.version <= installed { return release }
        guard let (_, checksum) = try? await httpClient.get(release.checksumURL, headers: ["User-Agent": userAgent]) else { return nil }
        switch checksum.statusCode {
        case 200, 302: return release
        case 404: throw ReleaseCheckError.noUsableRelease
        default: return nil
        }
    }

    private static func release(redirect response: HTTPURLResponse, platform: ReleasePlatform) -> ReleaseInfo? {
        let tagPrefix = pagePrefix + "releases/tag/v"
        guard response.statusCode == 302, let location = response.value(forHTTPHeaderField: "Location"), location.hasPrefix(tagPrefix),
              let version = AppVersion(String(location.dropFirst(tagPrefix.count))), location == tagPrefix + version.description else { return nil }
        let installer = downloadPrefix + "v\(version)/" + platform.installerName(version)
        guard let page = URL(string: location), let pkg = URL(string: installer),
              let checksum = URL(string: installer + ".sha256") else { return nil }
        return ReleaseInfo(version: version, pageURL: page, pkgURL: pkg, checksumURL: checksum)
    }

    static func parse(_ data: Data, platform: ReleasePlatform) throws -> ReleaseInfo {
        guard let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
            throw ReleaseCheckError.unreadable
        }
        guard !release.draft, !release.prerelease, let version = AppVersion(release.tagName) else {
            throw ReleaseCheckError.noUsableRelease
        }
        let pkgName = platform.installerName(version)
        func download(_ name: String) -> URL? {
            guard let asset = release.assets.first(where: { $0.name == name }),
                  asset.browserDownloadURL.hasPrefix(downloadPrefix), let url = URL(string: asset.browserDownloadURL),
                  ReleasePlatform.url(url, endsIn: name) else { return nil }
            return url
        }
        guard release.htmlURL.hasPrefix(pagePrefix), let page = URL(string: release.htmlURL),
              let pkg = download(pkgName), let checksum = download(pkgName + ".sha256") else {
            throw ReleaseCheckError.noUsableRelease
        }
        return ReleaseInfo(version: version, pageURL: page, pkgURL: pkg, checksumURL: checksum)
    }
}

private struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let htmlURL: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case draft, prerelease, assets
    }
}
