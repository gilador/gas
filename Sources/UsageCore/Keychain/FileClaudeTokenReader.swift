import Foundation

public struct FileClaudeTokenReader: TokenReader {
    public static let maxFileSize = 1_000_000

    private let fileURL: URL

    public init(fileURL: URL = FileClaudeTokenReader.defaultURL) {
        self.fileURL = fileURL
    }

    public static var defaultURL: URL { defaultURL(environment: ProcessInfo.processInfo.environment) }

    public static func defaultURL(environment: [String: String]) -> URL {
        let directory = environment["CLAUDE_CONFIG_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".claude", isDirectory: true)
        return directory.appendingPathComponent(".credentials.json")
    }

    public func readClaudeToken() throws -> ClaudeToken {
        let data = try readData()
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw TokenReaderError.malformed
        }
        // The file can hold other sign-ins, so a missing Claude entry means logged out, not broken.
        guard object["claudeAiOauth"] != nil else { throw TokenReaderError.notFound }
        return try ClaudeCredentials.parse(data)
    }

    #if os(Windows)
    private func readData() throws -> Data {
        switch SignInFileWindows.read(fileURL, maximumSize: Self.maxFileSize) {
        case .data(let data): return data
        case .notFound: throw TokenReaderError.notFound
        case .tooLarge: throw TokenReaderError.malformed
        case .busy, .refused: throw TokenReaderError.accessDenied
        }
    }
    #else
    private func readData() throws -> Data {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { throw TokenReaderError.notFound }
        if let size = (try? fm.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber,
           size.intValue > Self.maxFileSize {
            throw TokenReaderError.malformed
        }
        guard let data = fm.contents(atPath: fileURL.path) else { throw TokenReaderError.accessDenied }
        return data
    }
    #endif
}
