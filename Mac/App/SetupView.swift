import SwiftUI
import UsageCore

struct SetupView: View {
    @ObservedObject var model: SetupModel
    let onDone: () -> Void
    @AppStorage(ProviderSettings.key(.claude)) private var claudeEnabled = true
    @AppStorage(ProviderSettings.key(.openai)) private var openaiEnabled = true
    @AppStorage(ProviderSettings.key(.xai)) private var xaiEnabled = ProviderID.xai.isEnabledByDefault
    @AppStorage(ProviderSettings.key(.gemini)) private var geminiEnabled = ProviderID.gemini.isEnabledByDefault

    static let height = 160 + 90 * CGFloat(ProviderID.displayOrder.count)

    var body: some View {
        let _ = (claudeEnabled, openaiEnabled, xaiEnabled, geminiEnabled)
        VStack(alignment: .leading, spacing: 16) {
            Text("Set up providers")
                .font(.title2.bold())
            Text("Connect the tools gas uses to read your usage.")
                .foregroundStyle(.secondary)
            ForEach(ProviderID.displayOrder, id: \.self) { provider in
                if provider != .claude { Divider() }
                row(provider)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 500, alignment: .topLeading)
        .frame(minHeight: Self.height, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ provider: ProviderID) -> some View {
        let state = model.rows[provider] ?? .readError("Checking…")
        return HStack(alignment: .top, spacing: 12) {
            ProviderIcon(provider: provider, size: 22)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 5) {
                if state == .ready {
                    Label {
                        Text("\(provider.displayName) — ready")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                    }
                    .foregroundStyle(.green)
                    .accessibilityIdentifier("setup.row.\(provider.rawValue)")
                } else {
                    Text(provider.displayName).font(.headline)
                        .accessibilityIdentifier("setup.row.\(provider.rawValue)")
                    Text(statusText(state, provider: provider))
                        .font(.caption)
                        .foregroundStyle(state == .turnedOff ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if state != .ready && state != .turnedOff && !isBusy(state) && ProviderSettings.canTurnOff(provider) {
                    Button("Don't use") { model.dontUse(provider) }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            Spacer(minLength: 10)
            action(for: state, provider: provider)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func action(for state: SetupState, provider: ProviderID) -> some View {
        switch state {
        case .cliMissing:
            Button("Set up") { model.setUp(provider) }
        case .notLoggedIn, .loginTimedOut:
            Button("Sign in") { model.setUp(provider) }
        case .signInNeeded:
            VStack(alignment: .trailing, spacing: 6) {
                Button("Sign in") { model.signInAgain(provider) }
                Button("Try again") { model.tryAgain(provider) }
            }
        case .readError, .installFailed, .binaryNotFound, .loginCheckFailed, .cancelled:
            Button("Try again") { model.tryAgain(provider) }
        case .turnedOff:
            Button("Use") { model.use(provider) }
        case .ready, .rateLimited, .installing, .waitingForSignIn, .readingUsage:
            EmptyView()
        }
    }

    private func isBusy(_ state: SetupState) -> Bool {
        state == .installing || state == .waitingForSignIn || state == .readingUsage
    }

    private func installerSource(_ provider: ProviderID) -> String {
        switch provider {
        case .claude: return "Anthropic's"
        case .openai: return "OpenAI's"
        case .xai: return "xAI's"
        case .gemini: return "Google's"
        }
    }

    private func statusText(_ state: SetupState, provider: ProviderID) -> String {
        switch state {
        case .ready: return "Ready"
        case .cliMissing:
            let tool = CLITool.allCases.first { $0.provider == provider }?.displayName ?? provider.clientName
            return "\(tool) is not installed. Set up downloads \(installerSource(provider)) official installer and opens the sign-in page."
        case .notLoggedIn:
            if provider == .gemini {
                return "Not logged in. Sign in opens agy or Gemini CLI in Terminal so you can sign in with Google."
            }
            return "Not logged in. Sign in opens the sign-in page in your browser."
        case .rateLimited(let until):
            return "Server busy — next try at \(until.formatted(date: .omitted, time: .shortened))"
        case .readError(let reason), .signInNeeded(let reason): return "Can't read usage: \(reason)"
        case .turnedOff: return "Not used"
        case .installing: return "Installing…"
        case .waitingForSignIn:
            if provider == .gemini {
                return "Waiting for sign-in in Terminal and your browser…"
            }
            return "Waiting for sign-in in your browser…"
        case .readingUsage: return "Reading usage…"
        case .installFailed(let reason): return "Install failed: \(reason)"
        case .binaryNotFound: return "Installed, but gas can't find it"
        case .loginTimedOut: return "Sign-in not finished"
        case .loginCheckFailed: return "Can't check the login"
        case .cancelled: return "Setup stopped"
        }
    }
}
