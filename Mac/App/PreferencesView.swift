import SwiftUI
import AppKit
import ServiceManagement
import UsageCore

struct PreferencesView: View {
    static let defaultSize = NSSize(width: 580, height: 640)
    static let minimumSize = NSSize(width: 540, height: 360)

    @ObservedObject var viewModel: UsageViewModel
    let onSetup: () -> Void
    let onProviderOff: (ProviderID) -> Void
    let onWhatsNew: () -> Void
    @ObservedObject var aboutRequest: AboutRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burstStart: Date?

    @AppStorage("warningThreshold") private var warningThreshold = 65.0
    @AppStorage("criticalThreshold") private var criticalThreshold = 85.0
    @AppStorage("panelTransparency") private var panelTransparency = 0.05
    @AppStorage(DesktopPanelView.showAccountKey) private var panelShowAccount = false
    @AppStorage(PanelSpaceScope.key) private var panelSpaceScopeRaw = PanelSpaceScope.allScreens.rawValue
    @AppStorage(DesktopPanelView.extendedKey) private var panelExtended = false
    @AppStorage(DesktopPanelView.minimizedKey) private var panelMinimized = false
    @AppStorage(DesktopPanelView.horizontalKey) private var panelHorizontal = false
    @AppStorage(UsageDisplayMode.key) private var usageDisplayRaw = UsageDisplayMode.remaining.rawValue
    @AppStorage(MenuBarSize.key) private var menuBarFontSize = MenuBarSize.defaultFontSize
    @AppStorage(ProviderSettings.key(.claude)) private var claudeEnabled = true
    @AppStorage(ProviderSettings.key(.openai)) private var openaiEnabled = true
    @AppStorage(ProviderSettings.key(.xai)) private var xaiEnabled = ProviderID.xai.isEnabledByDefault
    @AppStorage(ProviderSettings.key(.gemini)) private var geminiEnabled = ProviderID.gemini.isEnabledByDefault
    @StateObject private var scroller = SettingsScroller()
    @State private var launchAtLogin = !DemoMode.isOn && SMAppService.mainApp.status == .enabled
    @State private var copiedDiagnostics = false
    @AppStorage(UpdateModel.autoCheckKey) private var checkForUpdates = true
    @ObservedObject private var updates = UpdateModel.shared
    @AppStorage(ProviderSettings.renewClaudeTokenKey) private var renewClaudeToken = true
    @AppStorage(ProviderSettings.renewOpenAITokenKey) private var renewOpenAIToken = true
    @AppStorage(TimeToEmptySettings.key) private var showTimeToEmpty = true
    @AppStorage(ResetDisplaySettings.key) private var showResetCountdown = true
    @AppStorage(ResetSettings.key) private var notifyNewReset = true
    @AppStorage(AnalyticsService.Key.disabled) private var analyticsDisabled = false
    @AppStorage(AnalyticsService.Key.details) private var analyticsDetails = false
    @AppStorage(HolidaySettings.key) private var holidayDecoration = true

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(scroller: scroller)
            Divider()
            page
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .task(id: aboutRequest.number) { await showAbout() }
    }

    private func showAbout() async {
        burstStart = nil
        guard aboutRequest.take() else { return }
        do {
            // A new window has no section headers to scroll to until its first layout.
            try await Task.sleep(for: .milliseconds(100))
            scroller.scroll(to: .about, animated: !reduceMotion)
            guard !reduceMotion else { return }
            try await Task.sleep(for: .milliseconds(350))
            burstStart = Date()
            try await Task.sleep(for: .seconds(HeartBurst.duration))
            burstStart = nil
        } catch {}
    }

    private var page: some View {
        Form {
            section(.general) {
                Toggle("Check for updates automatically", isOn: $checkForUpdates)
                HStack {
                    Button("Check for updates") { Task { await updates.check(manual: true) } }
                        .disabled(updates.phase == .checking)
                    Spacer()
                    if case .available = updates.phase {
                        Button("Update available") { Task { await updates.update() } }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Text(updateStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        guard !DemoMode.isOn else { return }
                        try? (enabled ? SMAppService.mainApp.register()
                                      : SMAppService.mainApp.unregister())
                    }
            }
            section(.display) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Slider(value: $menuBarFontSize, in: MenuBarSize.range, step: 1) { Text("Menu bar size") }
                            .accessibilityIdentifier("settings.menuBarFontSize")
                        Text("\(Int(MenuBarSize.fontSize(menuBarFontSize))) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    if menuBarFontSize > MenuBarSize.recommendedMax {
                        Text("Above \(Int(MenuBarSize.recommendedMax)) pt may be clipped in the menu bar.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Toggle("Show remaining", isOn: Binding(
                    get: { UsageDisplayMode.current(usageDisplayRaw) == .remaining },
                    set: { usageDisplayRaw = ($0 ? UsageDisplayMode.remaining : .used).rawValue }))
                    .accessibilityIdentifier("settings.usageDisplay")
                Toggle("Show time left until reset", isOn: $showResetCountdown)
                    .accessibilityIdentifier("settings.showResetCountdown")
                Toggle("Show pace forecast", isOn: $showTimeToEmpty)
                    .accessibilityIdentifier("settings.showTimeToEmpty")
            }
            section(.providers) {
                ForEach(ProviderID.displayOrder, id: \.self) { provider in
                    Toggle(isOn: binding(for: provider)) {
                        HStack(spacing: 6) {
                            ProviderIcon(provider: provider, size: 14)
                            Text(provider == .xai ? "xAI (Grok)" : provider.displayName)
                        }
                    }
                    .disabled(isOnlyEnabled(provider))
                    .help(providerHelp(for: provider))
                    .accessibilityIdentifier("settings.provider.\(provider.rawValue)")
                }
                Toggle("Renew Claude token automatically", isOn: $renewClaudeToken)
                    .disabled(!claudeEnabled)
                    .help("When the token expires or the server rejects it, gas runs Claude Code once in the background (one short Haiku reply) so it renews its token, or finds that it is logged out.")
                Toggle("Renew OpenAI token automatically", isOn: $renewOpenAIToken)
                    .disabled(!openaiEnabled)
                    .help("When the token expires, gas asks Codex for your limits once in the background, so that Codex renews its own token. This spends no prompt.")
                    .accessibilityIdentifier("settings.renewOpenAIToken")
                Button("Set up providers…", action: onSetup)
                    .accessibilityIdentifier("settings.setup")
            }
            section(.notifications) {
                NotificationPermissionRow(notifications: viewModel.notifications)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Warning %")
                        Spacer()
                        Text("\(Int(warningThreshold))").monospacedDigit()
                    }
                    Slider(value: Binding(get: { warningThreshold }, set: { warningThreshold = $0.rounded() }), in: 15...100)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Critical %")
                        Spacer()
                        Text("\(Int(criticalThreshold))").monospacedDigit()
                    }
                    Slider(value: Binding(get: { criticalThreshold }, set: { criticalThreshold = $0.rounded() }), in: 15...100)
                }
                Toggle(isOn: $notifyNewReset) {
                    Text("Tell me when I get a reset")
                    Text("Supported providers: OpenAI")
                }
            }
            section(.floatingPanel) {
                Toggle("Minimized panel", isOn: $panelMinimized)
                    .help("Floating panel: only the icon, the number and the age for each provider, without bars.")
                    .accessibilityIdentifier("settings.panelMinimized")
                Toggle("Double bars", isOn: $panelExtended)
                    .help("Floating panel: a session bar and a weekly bar side by side for each provider.")
                    .disabled(panelMinimized)
                    .accessibilityIdentifier("settings.panelExtended")
                Toggle("Horizontal panel", isOn: $panelHorizontal)
                    .accessibilityIdentifier("settings.panelHorizontal")
                Toggle("Holiday decoration", isOn: $holidayDecoration)
                    .help("A festive hat on the floating panel from December 17 to January 1.")
                    .accessibilityIdentifier("settings.holidayDecoration")
                Toggle("Show signed-in username", isOn: $panelShowAccount)
                    .help("Show the signed-in account name under each provider icon on the floating panel.")
                    .onChange(of: panelShowAccount) { _, enabled in
                        viewModel.accountDisplaySettingChanged(enabled: enabled)
                    }
                Picker("Show on", selection: $panelSpaceScopeRaw) {
                    ForEach(PanelSpaceScope.allCases, id: \.rawValue) { scope in
                        Text(scope.title).tag(scope.rawValue)
                    }
                }
                .help("Choose whether the floating panel appears across all screens and full-screen spaces, or on the main screen only.")
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Transparency")
                        Spacer()
                        Text("\(Int((panelTransparency * 100).rounded()))%").monospacedDigit()
                    }
                    Slider(value: Binding(get: { 1 - panelTransparency },
                                          set: { panelTransparency = ((1 - $0) * 20).rounded() / 20 }), in: 0...1)
                }
            }
            section(.privacy) {
                Toggle("Send an anonymous daily check-in", isOn: Binding(
                    get: { !analyticsDisabled },
                    set: { on in
                        analyticsDisabled = !on
                        AnalyticsService.shared.consentChanged()
                    }))
                Toggle("Share anonymous usage details", isOn: Binding(
                    get: { analyticsDetails },
                    set: { on in
                        analyticsDetails = on
                        AnalyticsService.shared.consentChanged()
                    }))
                    .disabled(analyticsDisabled)
                Link("What gas sends", destination: PrivacyNotice.telemetryURL)
            }
            section(.about) {
                Text("gas is free and open source, made for the community 🫶")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: URL(string: "https://github.com/gilador/gas")!) {
                    HStack(spacing: 6) {
                        Image("GitHubIcon").resizable().renderingMode(.template)
                            .frame(width: 14, height: 14)
                        Text("gilador/gas on GitHub")
                    }
                }
                Link(destination: FeedbackLinks.homepage) {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                            .frame(width: 14, height: 14)
                        Text("Homepage")
                    }
                }
                Button("Report a problem") { openFeedback(.bug) }
                    .buttonStyle(.link)
                Button("Suggest a feature") { openFeedback(.feature) }
                    .buttonStyle(.link)
                Button("★ Star on GitHub") { openFeedback(.star) }
                    .buttonStyle(.link)
                    .overlay {
                        if let burstStart {
                            TimelineView(.animation) { context in
                                HeartBurst(progress: context.date.timeIntervalSince(burstStart) / HeartBurst.duration)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                Button("What's new", action: onWhatsNew)
                    .buttonStyle(.link)
                Button(copiedDiagnostics ? "Copied — paste it into a message" : "Copy diagnostics", action: copyDiagnostics)
                Text(versionText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                Spacer()
            }
        }
        .formStyle(.grouped)
    }

    private func section<Content: View>(_ section: SettingsSection, @ViewBuilder content: () -> Content) -> some View {
        Section {
            content()
        } header: {
            Text(section.title)
                .accessibilityIdentifier("settings.section.\(section.rawValue)")
                .background(SettingsSectionMarker(section: section, scroller: scroller))
        }
    }

    private func openFeedback(_ kind: FeedbackKind) {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let os = AnalyticsPayload.osString(ProcessInfo.processInfo.operatingSystemVersion)
        switch kind {
        case .bug: NSWorkspace.shared.open(FeedbackLinks.bug(appVersion: version, os: os))
        case .feature: NSWorkspace.shared.open(FeedbackLinks.feature(appVersion: version, os: os))
        case .star: NSWorkspace.shared.open(FeedbackLinks.repo)
        }
        AnalyticsService.shared.recordFeedback(kind)
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return BuildOrigin.versionText("gas \(version) (\(build))", isOfficial: BuildOrigin.isOfficial(info: info))
    }

    private var updateStatus: String {
        let installed = updates.installed?.description ?? "?"
        switch updates.phase {
        case .idle: return "Version \(installed)"
        case .checking: return "Checking…"
        case .upToDate: return "Up to date (\(installed))"
        case .checkFailed(let message): return message
        case .available(let release): return "gas \(release.version.description) is available"
        case .downloading: return "Downloading…"
        case .failed(_, let message): return "Update failed: \(message)"
        }
    }

    private func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(viewModel.diagnosticsReport(), forType: .string)
        copiedDiagnostics = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { copiedDiagnostics = false }
    }

    private func providerHelp(for provider: ProviderID) -> String {
        switch provider {
        case .xai: return "Reads the Grok CLI's sign-in from ~/.grok/auth.json to show your Grok usage."
        case .gemini: return "Reads Antigravity (agy) or Gemini CLI sign-in to show your Gemini usage."
        default: return ""
        }
    }

    private func binding(for provider: ProviderID) -> Binding<Bool> {
        switch provider {
        case .claude: return Binding(get: { claudeEnabled }, set: { claudeEnabled = $0; changed(.claude, to: $0) })
        case .openai: return Binding(get: { openaiEnabled }, set: { openaiEnabled = $0; changed(.openai, to: $0) })
        case .xai: return Binding(get: { xaiEnabled }, set: { xaiEnabled = $0; changed(.xai, to: $0) })
        case .gemini: return Binding(get: { geminiEnabled }, set: { geminiEnabled = $0; changed(.gemini, to: $0) })
        }
    }

    private func isOnlyEnabled(_ provider: ProviderID) -> Bool {
        ProviderSettings.enabled() == [provider]
    }

    private func changed(_ provider: ProviderID, to enabled: Bool) {
        ProviderSettings.setEnabled(enabled, for: provider)
        if enabled {
            Task { await viewModel.refreshAfterCurrent(asking: [provider]) }
        } else {
            onProviderOff(provider)
        }
    }
}

private struct NotificationPermissionRow: View {
    @ObservedObject var notifications: NotificationManager

    var body: some View {
        HStack {
            Text(text).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if notifications.permission == .denied || notifications.permission == .notDetermined {
                Button("Open Notification Settings") { notifications.openSystemSettings() }
                    .fixedSize()
            }
        }
        .task { await notifications.refreshPermission() }
    }

    private var text: String {
        switch notifications.permission {
        case .allowed: return "macOS notifications are on for gas."
        case .notDetermined: return "gas has not been allowed to notify yet."
        case .denied: return "macOS notifications are off for gas."
        case .unavailable: return "Notifications need a team-signed build. Critical alerts show as a dialog."
        case .blockedBySigning: return "macOS only lets Developer ID signed apps notify. Critical alerts show as a dialog until then."
        }
    }
}
