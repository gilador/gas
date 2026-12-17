import Foundation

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
    case unreadable
    case noUsableRelease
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
    static let pagePrefix = "https://github.com/gilador/gas/"
    public static let downloadPrefix = "https://github.com/gilador/gas/releases/download/"

    private let httpClient: UsageHTTPClient
    private let userAgent: String
    private let platform: ReleasePlatform

    public init(httpClient: UsageHTTPClient, appVersion: String) {
        self.init(httpClient: httpClient, appVersion: appVersion, platform: .current)
    }

    init(httpClient: UsageHTTPClient, appVersion: String, platform: ReleasePlatform) {
        self.httpClient = httpClient
        self.userAgent = "gas/\(appVersion)"
        self.platform = platform
    }

    public func latest() async throws -> ReleaseInfo {
        let (data, response) = try await httpClient.get(Self.latestURL, headers: [
            "Accept": "application/vnd.github+json",
            "User-Agent": userAgent
        ])
        guard response.statusCode == 200 else { throw ReleaseCheckError.http(response.statusCode) }
        return try Self.parse(data, platform: platform)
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
