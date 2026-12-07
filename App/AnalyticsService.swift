import Foundation
import ServiceManagement
import UsageCore

enum FeedbackKind { case bug, feature, star }

@MainActor
final class AnalyticsService {
    static let shared = AnalyticsService()

    private let defaults = UserDefaults.standard
    private let client = AnalyticsClient(transport: URLSessionAnalyticsTransport())
    private var timer: Timer?
    private var checking = false
    private var counters: AnalyticsCounters
    var notificationsAllowed: @MainActor () async -> Bool = { false }

    enum Key {
        static let disabled = "analyticsDisabled"
        static let details = "analyticsDetailsEnabled"
        static let installID = "analyticsInstallID"
        static let lastSend = "analyticsLastSend"
        static let counters = "analyticsCounters"
        static let noticeSeen = "privacyNoticeSeenRevision"
    }

    private init() {
        counters = AnalyticsCounters.decode(UserDefaults.standard.data(forKey: Key.counters))
    }

    func start() {
        guard timer == nil else { return }
        Task { await checkNow() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in await AnalyticsService.shared.checkNow() }
        }
    }

    func recordMenuOpen() { mutate { $0.menuOpens += 1 } }

    func record(_ updated: UsageBoard, since previous: UsageBoard) {
        mutate { $0.record(updated, since: previous) }
    }

    func recordLowFuel(_ count: Int) {
        guard count > 0 else { return }
        mutate { $0.lowFuelWarnings += count }
    }

    func recordFeedback(_ kind: FeedbackKind) {
        mutate {
            switch kind {
            case .bug: $0.feedbackBugClicks += 1
            case .feature: $0.feedbackFeatureClicks += 1
            case .star: $0.starClicks += 1
            }
        }
    }

    func checkNow() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        if defaults.bool(forKey: Key.disabled) {
            reset()
            return
        }
        let key = Bundle.main.object(forInfoDictionaryKey: "GASAnalyticsKey") as? String ?? ""
        let now = Date()
        let gate = AnalyticsGate(
            hasKey: !key.isEmpty,
            disabled: false,
            doNotTrack: ProcessInfo.processInfo.environment["DO_NOT_TRACK"],
            noticeSeenRevision: defaults.object(forKey: Key.noticeSeen) as? Int,
            noticeRevision: PrivacyNotice.revision,
            detailsEnabled: defaults.bool(forKey: Key.details),
            lastSend: defaults.object(forKey: Key.lastSend) as? Date)
        let plan = AnalyticsDecision.plan(gate, now: now)
        guard plan != .skip else { return }
        let notifications = plan == .activeAndDetails ? await notificationsAllowed() : false
        let body: Data
        do {
            body = try AnalyticsPayload.batch(
                apiKey: key,
                installID: installID(),
                appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
                osVersion: ProcessInfo.processInfo.operatingSystemVersion,
                details: plan == .activeAndDetails ? details(notifications: notifications) : nil,
                now: now)
        } catch {
            return
        }
        let sent = counters
        guard await client.send(body) else { return }
        defaults.set(now, forKey: Key.lastSend)
        counters = counters.subtracting(sent)
        defaults.set(counters.encoded(), forKey: Key.counters)
    }

    private func mutate(_ change: (inout AnalyticsCounters) -> Void) {
        guard !defaults.bool(forKey: Key.disabled) else { return }
        change(&counters)
        defaults.set(counters.encoded(), forKey: Key.counters)
    }

    func analyticsTurnedOff() { reset() }

    private func reset() {
        counters = AnalyticsCounters()
        defaults.set(counters.encoded(), forKey: Key.counters)
    }

    private func installID() -> String {
        if let id = defaults.string(forKey: Key.installID), !id.isEmpty { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: Key.installID)
        return id
    }

    private func flag(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? value
    }

    private func details(notifications: Bool) -> AnalyticsDetails {
        let language = Locale.preferredLanguages.first
            .flatMap { Locale(identifier: $0).language.languageCode?.identifier } ?? "unknown"
        return AnalyticsDetails(
            providersEnabled: ProviderSettings.enabled(defaults: defaults),
            providersSignedOut: ProviderID.displayOrder.filter { counters.signedOut.contains($0) },
            errorCategories: counters.errors,
            menuOpens: counters.menuOpens,
            lowFuelWarnings: counters.lowFuelWarnings,
            feedbackBugClicks: counters.feedbackBugClicks,
            feedbackFeatureClicks: counters.feedbackFeatureClicks,
            starClicks: counters.starClicks,
            floatingPanel: defaults.bool(forKey: "showDesktopPanel"),
            forecast: TimeToEmptySettings.isEnabled(defaults: defaults),
            resetCountdown: flag(ResetDisplaySettings.key, default: true),
            doubleBars: flag(DesktopPanelView.extendedKey, default: false),
            horizontalPanel: flag(DesktopPanelView.horizontalKey, default: false),
            launchAtLogin: SMAppService.mainApp.status == .enabled,
            autoUpdate: flag(UpdateModel.autoCheckKey, default: true),
            renewClaudeToken: ProviderSettings.renewsClaudeToken(defaults: defaults),
            notifications: notifications,
            displayMode: UsageDisplayMode.current(defaults.string(forKey: UsageDisplayMode.key) ?? "").rawValue,
            language: language)
    }
}
