import Foundation

public struct CodexAuth: Sendable, Equatable {
    public let accessToken: String
    public let accountID: String?
    public let expiresAt: Date?
    public let accountEmail: String?

    public init(accessToken: String, accountID: String?, expiresAt: Date?, accountEmail: String? = nil) {
        self.accessToken = accessToken
        self.accountID = accountID
        self.expiresAt = expiresAt
        self.accountEmail = accountEmail
    }
}

public protocol CodexAuthReader: Sendable {
    func readCodexAuth() throws -> CodexAuth
}

public struct FileCodexAuthReader: CodexAuthReader {
    #if os(Windows)
    public static let maxFileSize = 256 * 1024
    #endif

    private let fileURL: URL
    private let includeAccountEmail: @Sendable () -> Bool

    public init(fileURL: URL = FileCodexAuthReader.defaultURL,
                includeAccountEmail: @escaping @Sendable () -> Bool = { false }) {
        self.fileURL = fileURL
        self.includeAccountEmail = includeAccountEmail
    }

    public static var defaultURL: URL { defaultURL(environment: ProcessInfo.processInfo.environment) }

    public static func defaultURL(environment: [String: String]) -> URL {
        let home = environment["CODEX_HOME"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex", isDirectory: true)
        return home.appendingPathComponent("auth.json")
    }

    public func readCodexAuth() throws -> CodexAuth {
        #if os(Windows)
        switch SignInFileWindows.read(fileURL, maximumSize: Self.maxFileSize) {
        case .data(let data): return try CodexCredentials.parse(data, includeEmail: includeAccountEmail())
        case .notFound: throw TokenReaderError.notFound
        case .tooLarge: throw TokenReaderError.malformed
        case .busy, .refused: throw TokenReaderError.accessDenied
        }
        #else
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { throw TokenReaderError.notFound }
        guard let data = fm.contents(atPath: fileURL.path) else { throw TokenReaderError.accessDenied }
        return try CodexCredentials.parse(data, includeEmail: includeAccountEmail())
        #endif
    }
}
