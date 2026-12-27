import AppKit
import Combine
import UsageCore

@MainActor
final class UpdateModel: ObservableObject {
    static let shared = UpdateModel()
    static let autoCheckKey = "checkForUpdates"
    static let skippedKey = "skippedUpdateVersion"

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case checkFailed(String)
        case available(ReleaseInfo)
        case downloading(ReleaseInfo)
        case failed(ReleaseInfo, String)
    }

    @Published private(set) var phase: Phase = .idle

    let installed: AppVersion?
    private let client: ReleaseClient
    private let downloader: UpdateDownloader
    private var timer: Timer?
    #if DEBUG
    private var isMadeUp = false
    #endif

    init() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        installed = AppVersion(version)
        client = ReleaseClient(httpClient: URLSessionHTTPClient(), appVersion: version)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        downloader = UpdateDownloader(directory: caches.appendingPathComponent("com.gilad.agentusage/updates", isDirectory: true))
        #if DEBUG
        if let madeUp = Self.madeUpPhase(environment: ProcessInfo.processInfo.environment) {
            phase = madeUp
            isMadeUp = true
        }
        #endif
    }

    #if DEBUG
    private static func madeUpPhase(environment: [String: String]) -> Phase? {
        guard let fake = DebugUpdate.parse(environment: environment) else { return nil }
        let version = fake.version
        let installer = ReleaseClient.downloadPrefix + "v\(version)/" + ReleasePlatform.macOS.installerName(version)
        guard let page = URL(string: "https://github.com/gilador/gas/releases/tag/v\(version)"), let pkg = URL(string: installer),
              let checksum = URL(string: installer + ".sha256") else { return nil }
        let release = ReleaseInfo(version: version, pageURL: page, pkgURL: pkg, checksumURL: checksum)
        switch fake.phase {
        case "", "available": return .available(release)
        case "downloading": return .downloading(release)
        case "failed": return .failed(release, "the download did not finish")
        default: return nil
        }
    }
    #endif

    var showsDot: Bool {
        switch phase {
        case .available, .downloading, .failed: return true
        case .idle, .checking, .upToDate, .checkFailed: return false
        }
    }

    static var autoCheckEnabled: Bool {
        UserDefaults.standard.object(forKey: autoCheckKey) as? Bool ?? true
    }

    func start() {
        #if DEBUG
        guard !isMadeUp else { return }
        #endif
        guard !DemoMode.isOn else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            Task { @MainActor in await self?.check(manual: false) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check(manual: false) }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    func check(manual: Bool) async {
        #if DEBUG
        guard !isMadeUp else { return }
        #endif
        guard manual || Self.autoCheckEnabled, let installed else { return }
        guard !DemoMode.isOn else {
            if manual { phase = .upToDate }
            return
        }
        switch phase {
        case .checking, .downloading: return
        default: break
        }
        if manual { phase = .checking }
        do {
            let latest = try await client.latest()
            UsageLog.note("update check latest=\(latest.version) installed=\(installed)")
            let skipped = manual ? nil : UserDefaults.standard.string(forKey: Self.skippedKey).flatMap(AppVersion.init)
            switch UpdateDecision.decide(installed: installed, latest: latest, skipped: skipped) {
            case .available(let release): phase = .available(release)
            case .upToDate, .skipped: phase = manual ? .upToDate : .idle
            }
        } catch {
            UsageLog.note("update check failed: \(Self.logCategory(error))")
            if manual { phase = .checkFailed(Self.checkStatus(error)) }
        }
    }

    func update() async {
        #if DEBUG
        guard !isMadeUp else { return }
        #endif
        guard !DemoMode.isOn else { return }
        let release: ReleaseInfo
        switch phase {
        case .available(let candidate), .failed(let candidate, _): release = candidate
        default: return
        }
        phase = .downloading(release)
        do {
            let file = try await downloader.download(release)
            UsageLog.note("update downloaded \(release.version)")
            guard NSWorkspace.shared.open(file) else {
                phase = .failed(release, "the Installer did not open")
                return
            }
            phase = .available(release)
        } catch {
            UsageLog.note("update download failed: \(Self.logCategory(error))")
            phase = .failed(release, Self.describe(error))
        }
    }

    func later() {
        guard case .available(let release) = phase else { return }
        UserDefaults.standard.set(release.version.description, forKey: Self.skippedKey)
        phase = .idle
    }

    func openReleasePage() {
        switch phase {
        case .available(let release), .downloading(let release), .failed(let release, _):
            NSWorkspace.shared.open(release.pageURL)
        default:
            break
        }
    }

    private static func logCategory(_ error: Error) -> String {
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

    private static func checkStatus(_ error: Error) -> String {
        if case ReleaseCheckError.busy = error { return describe(error) }
        return "Couldn't check: \(describe(error))"
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? UpdateDownloadError {
            switch error {
            case .checksumMismatch: return "the checksum does not match"
            case .checksumMissing: return "the release has no checksum"
            case .download(let message): return message
            }
        }
        if let error = error as? ReleaseCheckError {
            switch error {
            case .http(let code): return "GitHub answered HTTP \(code)"
            case .busy(let until): return ReleaseCheckError.busyText(until: until)
            case .noUsableRelease: return "no usable release"
            case .unreadable: return "GitHub's answer could not be read"
            }
        }
        return error.localizedDescription
    }
}
