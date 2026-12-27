import SwiftUI
import UsageCore

/// The circular arrows with the count: the same pair on the panel and in the menu.
struct ResetBadge: View {
    let count: String
    var glows = false
    var size: CGFloat = 9
    var help: String? = nil
    var onUse: (() -> Void)? = nil
    var identifier: String? = nil

    var body: some View {
        if let onUse {
            // A tap, not a Button: a Button would keep a drag that starts here from moving the panel.
            badge
                .onTapGesture(perform: onUse)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ResetText.use)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, onUse)
                .modifier(BadgeIdentifier(identifier: identifier, count: count))
        } else {
            badge
        }
    }

    private var badge: some View {
        HStack(spacing: 2) {
            ResetIcon(glows: glows, size: size)
            Text(count)
                .font(.system(size: size + 1, weight: .semibold).monospacedDigit())
                // On the text alone when there is no button, or the icon would take the identifier too.
                .modifier(BadgeIdentifier(identifier: onUse == nil ? identifier : nil, count: count))
        }
        .foregroundStyle(LimitPalette.healthy)
        .fixedSize()
        .contentShape(Rectangle())
        .help(help ?? "")
    }
}

private struct BadgeIdentifier: ViewModifier {
    let identifier: String?
    let count: String

    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier).demoValue(count)
        } else {
            content
        }
    }
}

struct ResetIcon: View {
    var glows = false
    var size: CGFloat = 9
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let period: TimeInterval = 2.4

    var body: some View {
        if glows && !reduceMotion {
            // The panel can glow for hours, so it redraws no more often than a slow pulse needs.
            TimelineView(.animation(minimumInterval: 1 / 15)) { context in
                let level = Self.level(at: context.date)
                icon
                    .opacity(0.55 + 0.45 * level)
                    .shadow(color: LimitPalette.healthy.opacity(0.9 * level), radius: 1 + 3 * level)
            }
        } else {
            icon
        }
    }

    private var icon: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(LimitPalette.healthy)
    }

    private static func level(at date: Date) -> Double {
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
        return 0.5 - 0.5 * cos(2 * .pi * phase)
    }
}
