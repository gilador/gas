import SwiftUI
import UsageCore

struct ProviderSection: View {
    let snapshot: UsageSnapshot
    var resets: () -> ResetState = { ResetState() }
    var onRetry: (() -> Void)? = nil
    var onSetup: (() -> Void)? = nil
    var onSignIn: (() -> Void)? = nil
    var onUseReset: () -> Void = {}
    var emptyAt: (UsageLimit) -> Date? = { _ in nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                ProviderIcon(provider: snapshot.provider, size: 12)
                Text(snapshot.provider.displayName)
                if resets().countText != nil {
                    Spacer()
                    TimelineView(.everyMinute) { _ in
                        let state = resets()
                        ResetBadge(count: state.countText ?? "", help: state.countHelp,
                                   onUse: state.button == .ready ? onUseReset : nil)
                    }
                }
            }
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            content
            if hasResetRow {
                // The button goes away by itself when the data gets too old for it.
                TimelineView(.everyMinute) { _ in resetRow(resets()) }
            }
            if snapshot.status.offersSignIn, let onSignIn {
                Button("Sign in…", action: onSignIn)
                    .buttonStyle(.link)
                    .font(.caption)
            } else if snapshot.status.needsSetup, let onSetup {
                Button("Set up…", action: onSetup)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }

    private var hasResetRow: Bool {
        let state = resets()
        return state.rowText != nil || state.result != nil
    }

    private func resetRow(_ state: ResetState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let row = state.rowText {
                HStack(spacing: 5) {
                    ResetIcon()
                    Text(row).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if state.button != .hidden {
                        Button(state.button == .checking ? ResetText.checking : ResetText.use, action: onUseReset)
                            .disabled(state.button == .checking)
                            .controlSize(.small)
                            .fixedSize()
                    }
                }
            }
            if let result = state.result {
                Text(result.text)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let page = result.pageURL {
                    Button(ResetText.openPage(snapshot.provider)) { NSWorkspace.shared.open(page) }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if snapshot.limits.isEmpty {
            skeleton
        } else if snapshot.status == .ok {
            rows
        } else {
            ZStack {
                VStack(alignment: .leading, spacing: 4) { rows }.opacity(0.7)
                RoundedRectangle(cornerRadius: 10)
                    .fill(.ultraThinMaterial)
                    .opacity(0.85)
                    .padding(-4)
                statusOverlay
            }
        }
    }

    private var rows: some View {
        ForEach(snapshot.limits) { LimitRow(limit: $0, emptyAt: snapshot.status == .ok ? emptyAt($0) : nil) }
    }

    private static let skeletonLabels = ["Session (5h)", "Weekly"]

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Self.skeletonLabels, id: \.self) { label in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(label).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Text("—").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    LimitBar(fraction: 0, color: .clear)
                }
            }
            if statusText != nil {
                statusLabel.font(.caption).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let onRetry, snapshot.status == .keychainDenied || (snapshot.status == .needsSignIn && onSignIn == nil) {
                    Button("Try again", action: onRetry)
                        .buttonStyle(.link)
                        .font(.caption)
                }
            } else {
                Text("Waiting for first data…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var statusOverlay: some View {
        VStack(spacing: 2) {
            statusLabel
                .font(.caption.bold())
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("Data from \(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
    }

    private var statusLabel: some View {
        Label(statusText ?? "", systemImage: statusIcon)
            .foregroundStyle(statusColor)
    }

    private var statusText: String? {
        switch snapshot.status {
        case .ok:
            return nil
        case .stale(let reason, _):
            return reason
        case .needsSignIn:
            return "Not logged in. \(snapshot.provider.signInHint)."
        case .keychainDenied:
            return "Keychain access denied — grant access."
        case .error(let message):
            return message
        case .rateLimited(let until, _):
            return "Rate limited — next try \(until.formatted(.relative(presentation: .named)))"
        }
    }

    private var statusIcon: String {
        switch snapshot.status {
        case .ok:
            return ""
        case .stale:
            return "clock.badge.exclamationmark"
        case .needsSignIn:
            return "person.crop.circle.badge.questionmark"
        case .keychainDenied:
            return "lock.slash"
        case .error:
            return "exclamationmark.triangle"
        case .rateLimited:
            return "hourglass"
        }
    }

    private var statusColor: Color {
        switch snapshot.status {
        case .ok:
            return .primary
        case .stale, .needsSignIn, .rateLimited:
            return .orange
        case .keychainDenied, .error:
            return .red
        }
    }
}
