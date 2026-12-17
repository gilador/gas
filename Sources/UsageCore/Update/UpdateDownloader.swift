import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum UpdateDownloadError: Error, Equatable {
    case download(String)
    case checksumMissing
    case checksumMismatch
}

public struct UpdateDownloader: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    private let directory: URL
    private let platform: ReleasePlatform
    private let fetch: Fetch

    public init(directory: URL, fetch: @escaping Fetch = UpdateDownloader.urlSessionFetch) {
        self.init(directory: directory, platform: .current, fetch: fetch)
    }

    public init(directory: URL, platform: ReleasePlatform, fetch: @escaping Fetch = UpdateDownloader.urlSessionFetch) {
        self.directory = directory
        self.platform = platform
        self.fetch = fetch
    }

    /// Saves the pkg only after its SHA-256 matches the release's checksum file, so a bad download is never opened.
    public func download(_ release: ReleaseInfo) async throws -> URL {
        try await downloadVerified(release).file
    }

    /// The saved file and the digest it matched, so a caller can check the file again right before it runs it.
    public func downloadVerified(_ release: ReleaseInfo) async throws -> (file: URL, sha256: String) {
        let fileName = platform.installerName(release.version)
        guard ReleasePlatform.url(release.pkgURL, endsIn: fileName),
              ReleasePlatform.url(release.checksumURL, endsIn: fileName + ".sha256") else {
            throw UpdateDownloadError.download("the download is not the expected file")
        }
        let destination = directory.appendingPathComponent(fileName, isDirectory: false)
        guard destination.deletingLastPathComponent().standardizedFileURL.pathComponents
                == directory.standardizedFileURL.pathComponents else {
            throw UpdateDownloadError.download("the download is not the expected file")
        }
        let checksumData: Data
        do {
            checksumData = try await fetch(release.checksumURL)
        } catch {
            throw UpdateDownloadError.download(error.localizedDescription)
        }
        guard let expected = Self.parseChecksum(checksumData, fileName: fileName) else {
            throw UpdateDownloadError.checksumMissing
        }
        let pkg: Data
        do {
            pkg = try await fetch(release.pkgURL)
        } catch {
            throw UpdateDownloadError.download(error.localizedDescription)
        }
        guard Self.sha256Hex(pkg) == expected else { throw UpdateDownloadError.checksumMismatch }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try pkg.write(to: destination, options: .atomic)
        return (destination, expected)
    }

    public static func fileMatches(_ file: URL, sha256: String) -> Bool {
        guard let data = try? Data(contentsOf: file) else { return false }
        return sha256Hex(data) == sha256.lowercased()
    }

    static func parseChecksum(_ data: Data, fileName: String) -> String? {
        guard let line = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).first else {
            return nil
        }
        let fields = line.split(whereSeparator: \.isWhitespace)
        guard fields.count == 2, let digest = fields.first?.lowercased(), digest.count == 64,
              digest.allSatisfy(\.isHexDigit) else {
            return nil
        }
        let name = fields[1].hasPrefix("*") ? String(fields[1].dropFirst()) : String(fields[1])
        return name == fileName ? digest : nil
    }

    static func sha256Hex(_ data: Data) -> String {
        Hashing.sha256(data).map { String(format: "%02x", $0) }.joined()
    }

    public static let urlSessionFetch: Fetch = { url in
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
