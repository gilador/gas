import Foundation
import UsageCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(Windows)
import WinSDK
#endif

public protocol ReleaseSource: Sendable {
    func latest() async throws -> ReleaseInfo
}

extension ReleaseClient: ReleaseSource {}

public enum UpdateAction: String, Sendable {
    case check, install, later
}

/// The Mac `UpdateModel` phases, plus `installing`: on Windows the installer closes and restarts gas by itself.
public enum UpdatePhase: Equatable, Sendable {
    case idle
    case checking
    case upToDate
    case checkFailed(UpdateFailure)
    case available(ReleaseInfo)
    case downloading(ReleaseInfo)
    case installing(ReleaseInfo)
    case failed(ReleaseInfo, UpdateFailure)

    var release: ReleaseInfo? {
        switch self {
        case .available(let release), .downloading(let release), .installing(let release), .failed(let release, _): return release
        case .idle, .checking, .upToDate, .checkFailed: return nil
        }
    }

    var showsDot: Bool { release != nil }
}

/// Every reason has a fixed text, so nothing a server or the system says reaches the UI.
public enum UpdateFailure: Equatable, Sendable {
    case http(Int)
    case busy(until: Date?)
    case unreadable
    case network
    case checksumMissing
    case checksumMismatch
    case download
    case saving
    case installerNotStarted
    case installerTimedOut

    func text(calendar: Calendar) -> String {
        switch self {
        case .http(let code): return "GitHub answered HTTP \(code)"
        case .busy(let until): return ReleaseCheckError.busyText(until: until, calendar: calendar)
        case .unreadable: return "GitHub's answer could not be read"
        case .network: return "GitHub could not be reached"
        case .checksumMissing: return "the release has no checksum"
        case .checksumMismatch: return "the checksum does not match"
        case .download: return "the download did not finish"
        case .saving: return "the download could not be saved"
        case .installerNotStarted: return "the installer did not start"
        case .installerTimedOut: return "the installer did not finish"
        }
    }

    static func check(_ error: Error) -> UpdateFailure {
        switch error {
        case ReleaseCheckError.http(let code): return .http(code)
        case ReleaseCheckError.busy(let until): return .busy(until: until)
        case ReleaseCheckError.unreadable, is DecodingError: return .unreadable
        default: return .network
        }
    }

    static func download(_ error: Error) -> UpdateFailure {
        switch error {
        case UpdateDownloadError.checksumMismatch: return .checksumMismatch
        case UpdateDownloadError.checksumMissing: return .checksumMissing
        case UpdateDownloadError.download: return .download
        default: return .saving
        }
    }

    /// The Mac's log categories.
    static func logCategory(_ error: Error) -> String {
        switch error {
        case is URLError: return "network"
        case ReleaseCheckError.http: return "http"
        case ReleaseCheckError.busy: return "rate_limit"
        case ReleaseCheckError.unreadable, is DecodingError: return "decode"
        case ReleaseCheckError.noUsableRelease: return "no_release"
        case UpdateDownloadError.checksumMismatch, UpdateDownloadError.checksumMissing: return "checksum"
        case UpdateDownloadError.download: return "download"
        default: return "other"
        }
    }
}

public enum UpdateSettings {
    /// The Mac key; kept out of the setting rules so that `setSetting` cannot change it.
    public static let skippedKey = "skippedUpdateVersion"
    public static let folderName = "updates"
    public static let firstCheckDelay: TimeInterval = 60
    public static let checkInterval: TimeInterval = 6 * 60 * 60
    public static let installTimeout: TimeInterval = 10 * 60
    public static let releasePage = "https://github.com/gilador/gas/releases/latest"
    public static let installerArguments = ["/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART"]
}

/// The Mac timers: one check a minute after start, then one every six hours from start.
struct UpdateSchedule {
    private var first: Date?
    private var next: Date

    init(start: Date) {
        first = start.addingTimeInterval(UpdateSettings.firstCheckDelay)
        next = start.addingTimeInterval(UpdateSettings.checkInterval)
    }

    mutating func due(_ now: Date) -> Bool {
        var due = false
        if let first, now >= first {
            self.first = nil
            due = true
        }
        if now >= next {
            while next <= now { next = next.addingTimeInterval(UpdateSettings.checkInterval) }
            due = true
        }
        return due
    }
}

public struct UpdateServices: Sendable {
    public var source: any ReleaseSource
    public var fetch: UpdateDownloader.Fetch
    public var launch: @Sendable (URL) -> Bool
    public var initialPhase: UpdatePhase
    /// Used when the app version is not a version number; only the debug release sets it.
    public var fallbackInstalled: AppVersion?

    public init(source: any ReleaseSource, fetch: @escaping UpdateDownloader.Fetch, launch: @escaping @Sendable (URL) -> Bool,
                initialPhase: UpdatePhase = .idle, fallbackInstalled: AppVersion? = nil) {
        self.source = source
        self.fetch = fetch
        self.launch = launch
        self.initialPhase = initialPhase
        self.fallbackInstalled = fallbackInstalled
    }

    /// Finds no release and never downloads or runs anything.
    public static var disabled: UpdateServices {
        UpdateServices(source: NoRelease(), fetch: { _ in throw URLError(.cancelled) }, launch: { _ in false })
    }

    public static func live(appVersion: String) -> UpdateServices {
        #if os(Windows)
        let launch: @Sendable (URL) -> Bool = InstallerLauncher.start
        #else
        let launch: @Sendable (URL) -> Bool = { _ in false }
        #endif
        return UpdateServices(source: ReleaseClient(httpClient: URLSessionHTTPClient(), appVersion: appVersion),
                              fetch: UpdateFetch.live(), launch: launch)
    }

    /// `GAS_DEBUG_UPDATE=<version>[:<phase>]` in debug builds: a made-up release with no network, optionally shown in a fixed phase.
    public static func debug(environment: [String: String], isDebug: Bool = ServiceEndpoints.isDebugBuild) -> UpdateServices? {
        guard let fake = debugRelease(environment: environment, isDebug: isDebug) else { return nil }
        return UpdateServices(source: FixedRelease(release: fake.release), fetch: { _ in throw URLError(.cancelled) },
                              launch: { _ in false }, initialPhase: fake.phase, fallbackInstalled: AppVersion("0"))
    }

    static func debugRelease(environment: [String: String], isDebug: Bool) -> (release: ReleaseInfo, phase: UpdatePhase)? {
        guard isDebug, let raw = environment["GAS_DEBUG_UPDATE"], !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        guard let version = AppVersion(parts[0]) else { return nil }
        let installer = ReleaseClient.downloadPrefix + "v\(version)/gas-\(version)-windows-x64.exe"
        guard let page = URL(string: "https://github.com/gilador/gas/releases/tag/v\(version)"), let pkg = URL(string: installer),
              let checksum = URL(string: installer + ".sha256") else { return nil }
        let release = ReleaseInfo(version: version, pageURL: page, pkgURL: pkg, checksumURL: checksum)
        switch parts.count > 1 ? parts[1] : "" {
        case "": return (release, .idle)
        case "available": return (release, .available(release))
        case "downloading": return (release, .downloading(release))
        case "installing": return (release, .installing(release))
        case "failed": return (release, .failed(release, .download))
        default: return nil
        }
    }
}

struct NoRelease: ReleaseSource {
    func latest() async throws -> ReleaseInfo { throw ReleaseCheckError.noUsableRelease }
}

struct FixedRelease: ReleaseSource {
    let release: ReleaseInfo
    func latest() async throws -> ReleaseInfo { release }
}

/// Downloads only from the repo's release downloads, over HTTPS to the end of any redirect, and never more than the limit.
public enum UpdateFetch {
    public static let checksumLimit = 64 * 1024
    public static let installerLimit = 512 * 1024 * 1024

    static func limit(for url: URL) -> Int {
        url.lastPathComponent.hasSuffix(".sha256") ? checksumLimit : installerLimit
    }

    public static func live() -> UpdateDownloader.Fetch {
        live(protocolClasses: nil, limit: limit(for:))
    }

    static func live(protocolClasses: [AnyClass]?, limit: @escaping @Sendable (URL) -> Int) -> UpdateDownloader.Fetch {
        { url in
            guard url.absoluteString.hasPrefix(ReleaseClient.downloadPrefix) else { throw URLError(.unsupportedURL) }
            let configuration = URLSessionConfiguration.default
            if let protocolClasses { configuration.protocolClasses = protocolClasses }
            let receiver = CappedReceiver(limit: limit(url))
            let session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            return try await receiver.load(URLRequest(url: url), in: session)
        }
    }
}

/// Counts the body while it arrives, so a download past its limit stops there instead of after it is all in memory.
final class CappedReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?
    private var body = Data()

    init(limit: Int) {
        self.limit = limit
    }

    func load(_ request: URLRequest, in session: URLSession) async throws -> Data {
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                self.continuation = continuation
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: result)
    }

    private func refuse(_ task: URLSessionTask, _ error: URLError.Code) {
        finish(.failure(URLError(error)))
        task.cancel()
    }

    private static func acceptable(_ response: URLResponse?) -> Bool {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return false }
        return http.url.map { $0.scheme?.lowercased() == "https" } ?? true
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard Self.acceptable(response) else {
            completionHandler(.cancel)
            return refuse(dataTask, .badServerResponse)
        }
        guard response.expectedContentLength <= Int64(limit) else {
            completionHandler(.cancel)
            return refuse(dataTask, .dataLengthExceedsMaximum)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard continuation != nil else { return lock.unlock() }
        guard body.count + data.count <= limit else {
            lock.unlock()
            return refuse(dataTask, .dataLengthExceedsMaximum)
        }
        body.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { return finish(.failure(error)) }
        guard Self.acceptable(task.response) else { return finish(.failure(URLError(.badServerResponse))) }
        lock.lock()
        let data = body
        lock.unlock()
        finish(.success(data))
    }
}

enum UpdateTexts {
    static func state(_ phase: UpdatePhase, installed: String, calendar: Calendar) -> UpdateState {
        let installed = installed.isEmpty ? "?" : installed
        let version = phase.release?.version.description
        let banner: UpdateBanner?
        let status: String
        let phaseName: UpdateState.Phase
        switch phase {
        case .idle:
            phaseName = .idle; status = "Version \(installed)"; banner = nil
        case .checking:
            phaseName = .checking; status = "Checking…"; banner = nil
        case .upToDate:
            phaseName = .upToDate; status = "Up to date (\(installed))"; banner = nil
        case .checkFailed(let failure):
            phaseName = .checkFailed; banner = nil
            let reason = failure.text(calendar: calendar)
            if case .busy = failure { status = reason } else { status = "Couldn't check: \(reason)" }
        case .available(let release):
            phaseName = .available
            status = "gas \(release.version) is available"
            banner = UpdateBanner(text: status, tone: .normal, busy: false, buttons: [
                UpdateButton(id: "later", label: "Later", style: .secondary),
                UpdateButton(id: "install", label: "Update", style: .primary)
            ])
        case .downloading(let release):
            phaseName = .downloading; status = "Downloading…"
            banner = UpdateBanner(text: "Downloading gas \(release.version)…", tone: .normal, busy: true, buttons: [])
        case .installing(let release):
            phaseName = .installing; status = "Installing…"
            banner = UpdateBanner(text: "Installing gas \(release.version)… gas will restart.", tone: .normal, busy: true, buttons: [])
        case .failed(_, let failure):
            phaseName = .failed
            status = "Update failed: \(failure.text(calendar: calendar))"
            banner = UpdateBanner(text: status, tone: .warning, busy: false, buttons: [
                UpdateButton(id: "openReleasePage", label: "Open release page", style: .secondary),
                UpdateButton(id: "install", label: "Try again", style: .primary)
            ])
        }
        let busy: Bool
        switch phase {
        case .checking, .downloading, .installing: busy = true
        default: busy = false
        }
        var installLabel: String?
        if case .available = phase { installLabel = "Update available" }
        return UpdateState(phase: phaseName, version: version, dot: phase.showsDot, banner: banner, statusText: status,
                           checkLabel: "Check for updates", checkEnabled: !busy, installLabel: installLabel,
                           releasePageUrl: UpdateSettings.releasePage)
    }
}

enum UpdateFolder {
    /// Removes every file in the folder; a file still in use (a running installer) stays until the next time.
    static func empty(_ folder: URL) {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names { try? files.removeItem(at: folder.appendingPathComponent(name)) }
    }

    static func prepare(_ folder: URL) -> Bool {
        #if os(Windows)
        guard PrivateFolder.make(folder) else { return false }
        #else
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return false }
        #endif
        empty(folder)
        return true
    }
}

#if os(Windows)
/// Starts the installer outside the engine: not in a job of the engine's, with no handles of the engine's, only the
/// system variables of the engine's environment, and away from the UI's job when Windows allows it, so it outlives
/// both processes it is about to replace.
enum InstallerLauncher {
    private static let breakawayFromJob: DWORD = 0x0100_0000
    private static let detachedProcess: DWORD = 0x0000_0008
    private static let newProcessGroup: DWORD = 0x0000_0200
    private static let unicodeEnvironment: DWORD = 0x0000_0400

    static func commandLine(_ file: URL, arguments: [String] = UpdateSettings.installerArguments) -> String {
        ([SignInConsole.windowsPath(file)] + arguments).map(SignInConsole.commandLineArgument)
            .joined(separator: " ")
    }

    static func start(_ file: URL) -> Bool {
        start(file, arguments: UpdateSettings.installerArguments, environment: ProcessInfo.processInfo.environment)
    }

    static func start(_ file: URL, arguments: [String], environment: [String: String]) -> Bool {
        let application = Array(SignInConsole.windowsPath(file).utf16) + [0]
        let folder = Array(SignInConsole.windowsPath(file.deletingLastPathComponent()).utf16) + [0]
        let base = detachedProcess | newProcessGroup | unicodeEnvironment
        for flags in [base | breakawayFromJob, base] {
            var line = Array(commandLine(file, arguments: arguments).utf16) + [0]
            var block = WindowsEnvironment.block(WindowsEnvironment.installer(from: environment))
            var startup = STARTUPINFOW()
            startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
            var info = PROCESS_INFORMATION()
            if CreateProcessW(application, &line, nil, nil, false, flags, &block, folder, &startup, &info) {
                CloseHandle(info.hThread)
                CloseHandle(info.hProcess)
                return true
            }
        }
        return false
    }
}
#endif
