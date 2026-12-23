import Foundation
import UsageCore

/// What the setup window shows, without the system calls that produce it.
public struct SetupInput: Equatable {
    public var rows: [ProviderID: SetupState]
    public var canInstall: Set<ProviderID>
    public var installPages: [ProviderID: URL]
    public var openRequest: Int
    public var firstRunReady: Bool

    public init(rows: [ProviderID: SetupState] = [:], canInstall: Set<ProviderID> = [], installPages: [ProviderID: URL] = [:],
                openRequest: Int = 0, firstRunReady: Bool = false) {
        self.rows = rows
        self.canInstall = canInstall
        self.installPages = installPages
        self.openRequest = openRequest
        self.firstRunReady = firstRunReady
    }
}

/// The Mac setup window's texts and buttons (`SetupView`), decided here so the UI only draws them.
public enum SetupRows {
    static let title = "Set up providers"
    static let subtitle = "Connect the tools gas uses to read your usage."
    static let doneLabel = "Done"
    static let checkingKind = "checking"

    public static func block(_ setup: SetupInput, settings: SettingsStore, platform: EnginePlatform,
                             now: Date, calendar: Calendar) -> SetupBlock {
        let enabled = settings.enabledProviders
        // As in the Mac's SetupView, a provider that is off by default has a row only while it is on.
        let shown = settings.providers.filter { $0.isEnabledByDefault || settings.isEnabled($0) }
        let rows = shown.map { provider in
            row(provider, state: setup.rows[provider], setup: setup, enabled: settings.isEnabled(provider),
                canDisable: enabled != [provider], platform: platform, now: now, calendar: calendar)
        }
        return SetupBlock(title: title, subtitle: subtitle, doneLabel: doneLabel, rows: rows,
                          busy: rows.contains { $0.busy },
                          needsAttention: rows.contains { $0.needsAttention },
                          openRequest: setup.openRequest)
    }

    static func row(_ provider: ProviderID, state: SetupState?, setup: SetupInput, enabled: Bool, canDisable: Bool,
                    platform: EnginePlatform, now: Date, calendar: Calendar) -> SetupRow {
        let name = provider.displayName
        guard let state else {
            return SetupRow(provider: provider.rawValue, name: name, kind: checkingKind, title: name,
                            statusText: "Checking…", tone: .normal, busy: true, needsAttention: false,
                            buttons: [], installPageUrl: nil)
        }
        let canInstall = setup.canInstall.contains(provider)
        let page = setup.installPages[provider]
        let busy = isBusy(state)
        var buttons = actions(state, canInstall: canInstall, hasPage: page != nil)
        if state != .ready && state != .turnedOff && !busy && canDisable {
            buttons.append(SetupButton(id: SetupAction.dontUse.rawValue, label: "Don't use", style: .link))
        }
        let offersPage = buttons.contains { $0.id == openInstallPage }
        return SetupRow(provider: provider.rawValue, name: name, kind: kind(state),
                        title: state == .ready ? "\(name) — ready" : name,
                        statusText: statusText(state, provider: provider, canInstall: canInstall, platform: platform,
                                               now: now, calendar: calendar),
                        tone: state == .ready ? .ready : state == .turnedOff ? .muted : .normal,
                        busy: busy,
                        needsAttention: enabled && state.needsUserAction,
                        buttons: buttons,
                        installPageUrl: offersPage ? page?.absoluteString : nil)
    }

    public static let openInstallPage = "openInstallPage"
    /// Gemini CLI installs with npm on Windows; without npm the row says so and offers the install page.
    public static let geminiNeedsNpm = "Gemini CLI needs npm — or install it yourself. Install Node.js, which includes npm, "
        + "then choose Try again, or install Gemini CLI from its install page."

    static func actions(_ state: SetupState, canInstall: Bool, hasPage: Bool) -> [SetupButton] {
        let tryAgain = SetupButton(id: SetupAction.tryAgain.rawValue, label: "Try again", style: .primary)
        let page = SetupButton(id: openInstallPage, label: "Open install page", style: .primary)
        switch state {
        case .cliMissing:
            if canInstall { return [SetupButton(id: SetupAction.setUp.rawValue, label: "Set up", style: .primary)] }
            return (hasPage ? [page] : []) + [tryAgain]
        case .notLoggedIn, .loginTimedOut:
            return [SetupButton(id: SetupAction.setUp.rawValue, label: "Sign in", style: .primary)]
        case .installFailed:
            return [tryAgain] + (hasPage ? [page] : [])
        case .readError, .binaryNotFound, .loginCheckFailed, .cancelled:
            return [tryAgain]
        case .turnedOff:
            return [SetupButton(id: SetupAction.use.rawValue, label: "Use", style: .primary)]
        case .ready, .rateLimited, .installing, .waitingForSignIn, .readingUsage:
            return []
        }
    }

    static func isBusy(_ state: SetupState) -> Bool {
        state == .installing || state == .waitingForSignIn || state == .readingUsage
    }

    static func kind(_ state: SetupState) -> String {
        switch state {
        case .ready: return "ready"
        case .cliMissing: return "cliMissing"
        case .notLoggedIn: return "notLoggedIn"
        case .rateLimited: return "rateLimited"
        case .readError: return "readError"
        case .turnedOff: return "turnedOff"
        case .installing: return "installing"
        case .waitingForSignIn: return "waitingForSignIn"
        case .readingUsage: return "readingUsage"
        case .installFailed: return "installFailed"
        case .binaryNotFound: return "binaryNotFound"
        case .loginTimedOut: return "loginTimedOut"
        case .loginCheckFailed: return "loginCheckFailed"
        case .cancelled: return "cancelled"
        }
    }

    static func installerSource(_ provider: ProviderID) -> String {
        switch provider {
        case .claude: return "Anthropic's"
        case .openai: return "OpenAI's"
        case .xai: return "xAI's"
        case .gemini: return "Google's"
        }
    }

    static func statusText(_ state: SetupState, provider: ProviderID, canInstall: Bool, platform: EnginePlatform,
                           now: Date, calendar: Calendar) -> String {
        if provider == .gemini, let text = geminiText(state, canInstall: canInstall, platform: platform) { return text }
        switch state {
        case .ready: return "Ready"
        case .cliMissing:
            let tool = CLITool.forProvider(provider)?.displayName ?? provider.clientName
            if canInstall {
                return "\(tool) is not installed. Set up downloads \(installerSource(provider)) official installer and opens the sign-in page."
            }
            return "\(tool) is not installed. Install it from \(installerSource(provider)) install page, then choose Try again."
        case .notLoggedIn:
            return "Not logged in. Sign in opens the sign-in page in your browser."
        case .rateLimited(let until):
            return "Server busy — next try at \(time(until, calendar: calendar))"
        case .readError(let reason): return "Can't read usage: \(readErrorReason(reason, platform: platform))"
        case .turnedOff: return "Not used"
        case .installing: return "Installing…"
        case .waitingForSignIn: return "Waiting for sign-in in your browser…"
        case .readingUsage: return "Reading usage…"
        case .installFailed(let reason): return "Install failed: \(InstallText.all.contains(reason) ? reason : InstallText.failed)"
        case .binaryNotFound: return "Installed, but gas can't find it"
        case .loginTimedOut: return "Sign-in not finished"
        case .loginCheckFailed: return "Can't check the login"
        case .cancelled: return "Setup stopped"
        }
    }

    /// As in the Mac's SetupView, with PowerShell for Terminal and npm alone for Homebrew or npm.
    static func geminiText(_ state: SetupState, canInstall: Bool, platform: EnginePlatform) -> String? {
        let windows = platform == .windows
        let console = windows ? "PowerShell" : "Terminal"
        switch state {
        case .cliMissing:
            guard canInstall else { return windows ? geminiNeedsNpm : nil }
            return "Antigravity (agy) or Gemini CLI is not installed. Set up installs Gemini CLI with "
                + (windows ? "npm" : "Homebrew or npm") + " and opens the sign-in."
        case .notLoggedIn:
            return "Not logged in. Sign in opens agy or Gemini CLI in \(console) so you can sign in with Google."
        case .waitingForSignIn:
            return "Waiting for sign-in in \(console) and your browser…"
        default:
            return nil
        }
    }

    /// The reason comes from a fetch status, so only gas's own texts pass.
    static func readErrorReason(_ reason: String, platform: EnginePlatform) -> String {
        switch reason {
        case "Waiting for first data…": return reason
        case "Keychain access denied": return platform == .windows ? "Sign-in file access denied" : reason
        default: return Sanitizer.message(reason)
        }
    }

    static func time(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }
}
