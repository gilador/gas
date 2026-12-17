import SwiftUI
import UsageCore

struct MenuBarLabelView: View {
    @ObservedObject var viewModel: UsageViewModel
    @ObservedObject private var updates = UpdateModel.shared
    @ObservedObject private var whatsNew = WhatsNewModel.shared
    @AppStorage(UsageDisplayMode.key) private var usageDisplayRaw = UsageDisplayMode.remaining.rawValue
    @AppStorage(MenuBarSize.key) private var menuBarFontSize = MenuBarSize.defaultFontSize
    @AppStorage(ProviderSettings.key(.claude)) private var claudeEnabled = true
    @AppStorage(ProviderSettings.key(.openai)) private var openaiEnabled = true
    @AppStorage(ProviderSettings.key(.xai)) private var xaiEnabled = ProviderID.xai.isEnabledByDefault
    @AppStorage(ProviderSettings.key(.gemini)) private var geminiEnabled = ProviderID.gemini.isEnabledByDefault
    @AppStorage(TimeToEmptySettings.key) private var showTimeToEmpty = true
    private var mode: UsageDisplayMode { .current(usageDisplayRaw) }
    private var fontSize: Double { MenuBarSize.fontSize(menuBarFontSize) }

    var body: some View {
        let _ = (claudeEnabled, openaiEnabled, xaiEnabled, geminiEnabled, showTimeToEmpty)
        TimelineView(.everyMinute) { context in
            HStack(spacing: 2) {
                ForEach(Array(ProviderSettings.enabled().enumerated()), id: \.element) { index, provider in
                    if index > 0 {
                        Text("|").padding(.horizontal, 1)
                    }
                    ProviderIcon(provider: provider, size: MenuBarSize.iconSize(for: fontSize))
                    usageText(for: provider, now: context.date)
                        .font(.system(size: fontSize, weight: .medium).monospacedDigit())
                }
            }
        }
        .padding(.horizontal, 4)
        .overlay(alignment: .topTrailing) {
            if updates.showsDot || whatsNew.hasUnseen {
                Circle().fill(Color.accentColor).frame(width: 5, height: 5)
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private func usageText(for provider: ProviderID, now: Date) -> some View {
        if let lowFuel = viewModel.lowFuelTime(provider, now: now), lowFuel > now {
            HStack(spacing: 1) {
                Image(systemName: "fuelpump")
                Text(UsageForecast.text(until: lowFuel, now: now))
            }
            .foregroundStyle(.orange)
        } else {
            Text(percentText(for: provider))
        }
    }

    private func percentText(for provider: ProviderID) -> String {
        viewModel.board.snapshot(for: provider)?.headlineLimit
            .map { "\(mode.percent(for: $0))%" } ?? "—"
    }
}
