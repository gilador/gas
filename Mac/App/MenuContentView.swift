import SwiftUI
import UsageCore

struct MenuContentView: View {
    @ObservedObject var viewModel: UsageViewModel
    @ObservedObject var resets: ResetActions
    let onSettings: () -> Void
    let onAbout: () -> Void
    let onSetup: () -> Void
    let onSignIn: (ProviderID) -> Void
    let onQuit: () -> Void
    @ObservedObject private var updates = UpdateModel.shared
    @ObservedObject private var whatsNew = WhatsNewModel.shared
    @State private var hoversRefresh = false
    @State private var showsWhatsNew = false
    @AppStorage("showDesktopPanel") private var showDesktopPanel = true
    @AppStorage(ProviderSettings.key(.claude)) private var claudeEnabled = true
    @AppStorage(ProviderSettings.key(.openai)) private var openaiEnabled = true
    @AppStorage(ProviderSettings.key(.xai)) private var xaiEnabled = ProviderID.xai.isEnabledByDefault
    @AppStorage(ProviderSettings.key(.gemini)) private var geminiEnabled = ProviderID.gemini.isEnabledByDefault
    @AppStorage(TimeToEmptySettings.key) private var showTimeToEmpty = true

    var body: some View {
        let _ = (claudeEnabled, openaiEnabled, xaiEnabled, geminiEnabled, showTimeToEmpty)
        VStack(alignment: .leading, spacing: 8) {
            Text("g · a · s")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    if whatsNew.hasUnseen && !showsWhatsNew {
                        Button {
                            showsWhatsNew = true
                            whatsNew.markSeen()
                        } label: {
                            ShinyText(text: "What's new", color: .blue)
                                .font(.caption.bold())
                        }
                        .buttonStyle(.plain)
                    }
                }
            if showsWhatsNew {
                Divider()
                WhatsNewView(embedded: true) { showsWhatsNew = false }
            } else {
                usage
            }
        }
        .padding(12)
        .frame(width: 280)
        .onAppear { resets.menuOpened() }
    }

    @ViewBuilder
    private var usage: some View {
        if updates.showsDot {
            Divider()
            UpdateBanner(updates: updates)
        }
        Divider()
        if viewModel.board.isEmpty {
            Text("Loading…")
        } else {
            ForEach(Array(viewModel.visibleSnapshots.enumerated()), id: \.element.provider) { index, snapshot in
                if index > 0 { Divider() }
                ProviderSection(snapshot: snapshot,
                                resets: { resets.state(for: snapshot) },
                                onRetry: { Task { await viewModel.refreshAfterCurrent(asking: [snapshot.provider]) } },
                                onSetup: onSetup,
                                onSignIn: { onSignIn(snapshot.provider) },
                                onUseReset: { resets.use(snapshot.provider) },
                                emptyAt: { viewModel.emptyAt(snapshot.provider, $0, now: Date()) })
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let footer = viewModel.refreshCounter.footerText(now: context.date) {
                    Text(footer)
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("popup.updated")
                        #if DEBUG
                        .modifier(DemoFetchTime(updated: viewModel.refreshCounter.updated))
                        #endif
                }
            }
        }
        Divider()
        HStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let waiting = viewModel.manualDebounceEnd(now: context.date) != nil
                Button { Task { await viewModel.refresh(manual: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(waiting || viewModel.isRefreshing)
                .help(waiting ? "" : "Refresh now")
                .accessibilityIdentifier("popup.refresh")
                // A disabled button gets no hover, so a clear layer on top reads it while the button can't be clicked anyway.
                .overlay {
                    if waiting {
                        Color.clear.contentShape(Rectangle()).onHover { hoversRefresh = $0 }
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if hoversRefresh {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if let end = viewModel.manualDebounceEnd(now: context.date) {
                            HoverHint(text: waitText(until: end, now: context.date))
                        }
                    }
                    .offset(y: -28)
                }
            }

            Button(action: onSettings) {
                Image(systemName: "gearshape")
                    .overlay(alignment: .topTrailing) {
                        if updates.showsDot {
                            Circle().fill(Color.accentColor).frame(width: 5, height: 5).offset(x: 2, y: -2)
                        }
                    }
            }
            .buttonStyle(.plain)
            .help("Preferences")
            .accessibilityIdentifier("popup.settings")

            Button(action: onAbout) {
                Image(systemName: "heart")
            }
            .buttonStyle(.plain)
            .help("About gas")
            .accessibilityLabel("About gas")

            Button(action: onQuit) {
                Image(systemName: "power")
            }
            .buttonStyle(.plain)
            .help("Quit")
            .accessibilityIdentifier("popup.quit")

            #if DEBUG
            if ResetActions.isDemo {
                Button { resets.addDemoReset() } label: {
                    Image(systemName: "plus.circle")
                }
                .buttonStyle(.plain)
                .help("Demo: add a reset")
                Button { NotificationCenter.default.post(name: .debugCriticalNotice, object: nil) } label: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .buttonStyle(.plain)
                .help("Demo: critical limit dialog")
            }
            #endif

            Spacer()

            Toggle("Floating panel", isOn: $showDesktopPanel)
                .toggleStyle(.checkbox)
        }
    }

    private func waitText(until end: Date, now: Date) -> String {
        let seconds = max(1, Int(end.timeIntervalSince(now).rounded(.up)))
        return "Try again in \(seconds) second\(seconds == 1 ? "" : "s")"
    }
}

#if DEBUG
/// The time of the last fetch for a test to read; VoiceOver outside demo mode keeps reading the text.
private struct DemoFetchTime: ViewModifier {
    let updated: Date?

    func body(content: Content) -> some View {
        if DemoMode.isOn, let updated {
            content.accessibilityValue(updated.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        } else {
            content
        }
    }
}
#endif

struct LimitRow: View {
    let limit: UsageLimit
    let id: String
    var emptyAt: Date? = nil
    @AppStorage(UsageDisplayMode.key) private var usageDisplayRaw = UsageDisplayMode.remaining.rawValue
    @AppStorage(ResetDisplaySettings.key) private var showResetCountdown = true
    private var mode: UsageDisplayMode { .current(usageDisplayRaw) }
    @State private var showsTimeLeft = false
    @State private var showsEmptyHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(limit.label).font(.callout).lineLimit(1)
                Spacer()
                TimelineView(.everyMinute) { context in
                    if let emptyAt, UsageForecast.isLowFuel(emptyAt, now: context.date) {
                        Image(systemName: "fuelpump")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .contentShape(Rectangle())
                            .onHover { showsEmptyHint = $0 }
                            .overlay(alignment: .bottomTrailing) {
                                if showsEmptyHint {
                                    HoverHint(text: "Empty in \(UsageForecast.text(until: emptyAt, now: context.date)) at this pace")
                                        .offset(y: -20)
                                }
                            }
                    }
                }
                TimelineView(.everyMinute) { context in
                    usageText(now: context.date)
                        .accessibilityIdentifier("\(id).value")
                }
                .font(.callout.monospacedDigit())
                .lineLimit(1)
                .layoutPriority(1)
            }
            LimitBar(fraction: mode.fraction(for: limit), color: LimitPalette.color(for: limit))
            if let reset = limit.resetsAt {
                HStack(spacing: 3) {
                    TimelineView(.everyMinute) { context in
                        Text("Resets \(showResetCountdown ? ResetTime.countdown(until: reset, now: context.date) : ResetTime.text(for: reset, now: context.date))")
                            .accessibilityIdentifier("\(id).reset")
                    }
                    Image(systemName: "info.circle")
                        .contentShape(Rectangle())
                        .onHover { showsTimeLeft = $0 }
                }
                .font(.caption2).foregroundStyle(.secondary)
                .overlay(alignment: .bottomLeading) {
                    if showsTimeLeft {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            HoverHint(text: showResetCountdown
                                      ? "Resets \(ResetTime.text(for: reset, now: context.date))"
                                      : ResetTime.remaining(until: reset, now: context.date))
                        }
                        .offset(y: -18)
                    }
                }
            }
        }
    }

    private func usageText(now: Date) -> Text {
        let percent = Text("\(mode.percent(for: limit))%" + (mode == .remaining ? " left" : ""))
        guard let emptyAt, emptyAt > now, !UsageForecast.isLowFuel(emptyAt, now: now) else { return percent }
        return percent + Text(" · empty in \(UsageForecast.text(until: emptyAt, now: now))").foregroundStyle(.secondary)
    }
}

/// A hint drawn inside the menu: a popover is its own window, and opening it ends the hover that showed it.
struct HoverHint: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.15)))
            .fixedSize()
            .allowsHitTesting(false)
    }
}
