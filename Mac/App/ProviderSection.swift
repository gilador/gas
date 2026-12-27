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

    private var id: String { "popup.provider.\(snapshot.provider.rawValue)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                ProviderIcon(provider: snapshot.provider, size: 12)
                Text(snapshot.provider.displayName)
                    .accessibilityIdentifier(id)
                if resets().countText != nil {
                    Spacer()
                    TimelineView(.everyMinute) { _ in
                        let state = resets()
                        ResetBadge(count: state.countText ?? "", help: state.countHelp,
                                   onUse: state.button == .ready ? onUseReset : nil, identifier: "\(id).resets")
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
            if retriesInNotice, !snapshot.status.offersSignIn || onSignIn == nil, let onSetup {
                Button("Set up…", action: onSetup)
                    .buttonStyle(.link)
                    .font(.caption)
                    .accessibilityIdentifier("popup.setup")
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
                            .accessibilityIdentifier("\(id).useReset")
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
            statusNotice
            VStack(alignment: .leading, spacing: 4) { rows }.opacity(0.6)
        }
    }

    private var rows: some View {
        ForEach(snapshot.limits) { LimitRow(limit: $0, id: "\(id).limit.\($0.id)", emptyAt: snapshot.status == .ok ? emptyAt($0) : nil) }
    }

    private static let skeletonLabels = ["Session (5h)", "Weekly"]

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 4) {
            if statusText != nil {
                statusNotice
            }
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
            if statusText == nil {
                Text("Waiting for first data…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var statusNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: statusIcon)
                .font(.caption.bold())
                .foregroundStyle(statusColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(statusText ?? "")
                    .font(.caption.bold())
                    .foregroundStyle(statusColor)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if !snapshot.limits.isEmpty {
                    Text("Data from \(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            noticeButton
                .controlSize(.small)
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(statusColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private var noticeButton: some View {
        if snapshot.status.offersSignIn, let onSignIn {
            Button("Sign in…", action: onSignIn)
        } else if retriesInNotice, let onRetry {
            Button("Try again", action: onRetry)
        } else if snapshot.status.needsSetup, let onSetup {
            Button("Set up…", action: onSetup)
                .accessibilityIdentifier("popup.setup")
        }
    }

    private var retriesInNotice: Bool {
        onRetry != nil && (snapshot.status == .keychainDenied || snapshot.status == .needsSignIn)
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
