import SwiftUI
import UsageCore

enum PrivacyNotice {
    static let revision = 1
    static let seenKey = "privacyNoticeSeenRevision"
    static let telemetryURL = URL(string: "https://github.com/gilador/gas/blob/main/docs/telemetry.md")!

    static var needsShowing: Bool {
        PrivacyNoticeDecision.shouldShow(lastSeen: UserDefaults.standard.object(forKey: seenKey) as? Int, latest: revision)
    }

    @MainActor
    static func save(checkIn: Bool, details: Bool) {
        let defaults = UserDefaults.standard
        defaults.set(!checkIn, forKey: AnalyticsService.Key.disabled)
        defaults.set(details, forKey: AnalyticsService.Key.details)
        defaults.set(revision, forKey: seenKey)
        if !checkIn { AnalyticsService.shared.analyticsTurnedOff() }
        Task { await AnalyticsService.shared.checkNow() }
    }
}

@MainActor
final class PrivacyNoticeModel: ObservableObject {
    @Published var checkIn: Bool
    @Published var details: Bool

    init(defaults: UserDefaults = .standard) {
        checkIn = !defaults.bool(forKey: AnalyticsService.Key.disabled)
        details = defaults.bool(forKey: AnalyticsService.Key.details)
    }

    func save() { PrivacyNotice.save(checkIn: checkIn, details: details && checkIn) }
}

struct PrivacyNoticeView: View {
    @ObservedObject var model: PrivacyNoticeModel
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Help improve gas").font(.title2.bold())
            Toggle(isOn: $model.checkIn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep gas growing.").fontWeight(.semibold)
                    Text("One anonymous check-in a day. A bigger user count brings more contributors and more features.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: $model.details) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Help decide what gets built next.").fontWeight(.semibold)
                    Text("Share which features you use and which errors you hit, so fixes and new providers go where they matter. Never your usage numbers or accounts.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(!model.checkIn)
            HStack {
                Link("What gas sends", destination: PrivacyNotice.telemetryURL)
                Text("Change any time in Settings.").foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
            }
            .font(.caption)
        }
        .toggleStyle(.checkbox)
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 420)
    }
}
