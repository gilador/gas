import AppKit
import SwiftUI
import UsageCore

struct DialogBadge {
    let symbol: String
    let accent: Color

    static let critical = DialogBadge(symbol: "exclamationmark.triangle.fill", accent: LimitPalette.critical)
    static let reset = DialogBadge(symbol: "arrow.triangle.2.circlepath", accent: LimitPalette.healthy)
}

struct DialogNotice: Identifiable {
    enum Kind: Comparable { case critical, reset }

    let kind: Kind
    let title: String
    let body: String

    var id: Kind { kind }

    static func critical(_ text: String) -> DialogNotice {
        DialogNotice(kind: .critical, title: "Critical gas limit reached", body: text)
    }

    static func reset(_ notice: ResetNotice) -> DialogNotice {
        DialogNotice(kind: .reset, title: notice.title, body: notice.body)
    }

    var badge: DialogBadge {
        switch kind {
        case .critical: return .critical
        case .reset: return .reset
        }
    }
}

struct ConfirmationRequest {
    let title: String
    let body: String
    let badge: DialogBadge?
    let action: String
    let actionColor: Color

    static func useReset(_ provider: ProviderID) -> ConfirmationRequest {
        ConfirmationRequest(title: ResetText.confirmationTitle(provider), body: ResetText.confirmationDetail(provider),
                            badge: .reset, action: ResetText.use, actionColor: LimitPalette.healthy)
    }

    static let quit = ConfirmationRequest(
        title: "Quit gas?", body: "The menu bar item and desktop panel will stop updating until you reopen the app.",
        badge: nil, action: "Quit", actionColor: .primary)
}

typealias NoticeDialogQueue = DialogQueue<DialogNotice, ConfirmationRequest>

/// Shows every dialog of gas in one card. A normal window: a modal one would hold the main queue, and every refresh with it.
@MainActor
final class NoticeDialogPresenter {
    private let queue = NoticeDialogQueue()
    private var panel: NoticePanel?
    private var host: TrackingHostingView<NoticeDialogView>?
    private let pointer = PointerTracker()

    init() {
        queue.onChange = { [weak self] in self?.update() }
    }

    func show(_ notice: DialogNotice) { queue.add(notice) }

    /// `answer` gets true only from a click on the action button.
    func confirm(_ request: ConfirmationRequest, answer: @escaping (Bool) -> Void) {
        queue.ask(request, answer: answer)
    }

    /// For a gas menu that closes: it may have covered the action button until now.
    func rearm() { queue.rearm() }

    private func update() {
        // The card moves under a still pointer, so the old position says nothing about the new buttons.
        pointer.location = nil
        guard let content = queue.content else { return close() }
        let view = NoticeDialogView(content: content, icon: NSApp.applicationIconImage, pointer: pointer,
                                    onDismiss: { [weak self] in self?.queue.dismissNotices() },
                                    onAnswer: { [weak self] in
                                        let press = self?.panel?.takePress()
                                        self?.queue.answer($0, confirmed: $1, pressedAt: press?.time,
                                                           clickCount: press?.clickCount ?? 1)
                                    })
        if let host {
            host.rootView = view
        } else {
            makePanel(view)
        }
        guard let panel, let host else { return }
        center(panel, size: host.fittingSize)
        // Not key and no activation: a Return typed in another app must not press the button unseen.
        panel.orderFrontRegardless()
    }

    private func close() {
        panel?.orderOut(nil)
        panel = nil
        host = nil
    }

    private func makePanel(_ view: NoticeDialogView) {
        let panel = NoticePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        let host = TrackingHostingView(rootView: view)
        host.tracker = pointer
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        panel.setAccessibilityIdentifier("dialog")
        self.panel = panel
        self.host = host
    }

    private func center(_ panel: NSPanel, size: NSSize) {
        let screen = (panel.isVisible ? panel.screen : nil) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded())
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

/// `GlassPanel` calls itself key for the glass, so this one also refuses to become key and drops every key event.
final class NoticePanel: GlassPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    struct Press: Equatable {
        /// On the clock of `ProcessInfo.systemUptime`.
        let time: TimeInterval
        let clickCount: Int
    }

    /// Taken from the mouse-down, because the release of a long press reports 0 clicks.
    private var press: Press?

    /// Each press is good for one answer.
    func takePress() -> Press? {
        defer { press = nil }
        return press
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown || event.type == .keyUp { return }
        if event.type == .leftMouseDown { press = Press(time: event.timestamp, clickCount: event.clickCount) }
        super.sendEvent(event)
        if event.type == .leftMouseUp { forgetPress() }
    }

    /// A press that ended beside the button must not count for a later accessibility press. Async: the button answers first.
    private func forgetPress() {
        let ended = press
        DispatchQueue.main.async { [weak self] in
            if self?.press == ended { self?.press = nil }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool { false }
}

struct NoticeDialogView: View {
    let content: NoticeDialogQueue.Content
    let icon: NSImage
    let pointer: PointerTracker
    let onDismiss: () -> Void
    let onAnswer: (_ ticket: Int, _ confirmed: Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false

    var body: some View {
        let shown = entered || reduceMotion
        VStack(spacing: 14) {
            switch content {
            case .notices(let notices):
                let single = notices.count == 1 ? notices.first : nil
                VStack(spacing: 10) {
                    header(single?.badge)
                    VStack(spacing: 14) {
                        ForEach(notices) { notice in
                            if notice.id != notices.first?.id {
                                Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
                            }
                            section(notice.title, notice.body, symbol: single == nil ? notice.badge : nil)
                        }
                    }
                }
                DialogButton(title: "Copy that", color: single?.badge.accent ?? .primary, pointer: pointer, action: onDismiss)
                    .accessibilityIdentifier("dialog.primary")
            case .confirmation(let request, let ticket):
                VStack(spacing: 10) {
                    header(request.badge)
                    section(request.title, request.body)
                }
                HStack(spacing: 6) {
                    DialogButton(title: ResetText.cancel, color: .secondary, fillsWidth: true, pointer: pointer) {
                        onAnswer(ticket, false)
                    }
                    .accessibilityIdentifier("dialog.secondary")
                    DialogButton(title: request.action, color: request.actionColor, fillsWidth: true, pointer: pointer) {
                        onAnswer(ticket, true)
                    }
                    .accessibilityIdentifier("dialog.primary")
                }
                // New buttons for each confirmation: a press that began on the last one must not end on this one.
                .id(ticket)
            }
        }
        .padding(EdgeInsets(top: 20, leading: 18, bottom: 12, trailing: 18))
        .frame(width: 260)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(PanelGlass(cornerRadius: 14))
        .scaleEffect(shown ? 1 : 0.92)
        .opacity(shown ? 1 : 0)
        .environment(\.colorScheme, .dark)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { entered = true }
        }
    }

    private func header(_ badge: DialogBadge?) -> some View {
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: 44, height: 44)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge.symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(badge.accent)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(badge.accent.opacity(0.25)))
                        .background(Circle().fill(Color(white: 0.12)))
                        .offset(x: 5, y: 5)
                }
            }
            .accessibilityHidden(true)
    }

    private func section(_ title: String, _ detail: String, symbol: DialogBadge? = nil) -> some View {
        VStack(spacing: 6) {
            titleText(title, symbol)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityLabel(title)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("dialog.message")
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    /// The symbol is part of the text, so it stays on the first line when a long title wraps.
    private func titleText(_ title: String, _ symbol: DialogBadge?) -> Text {
        guard let symbol else { return Text(title) }
        let image = Text(Image(systemName: symbol.symbol)).font(.system(size: 13, weight: .semibold)).foregroundStyle(symbol.accent)
        return image + Text(" " + title)
    }
}

private struct DialogButton: View {
    let title: String
    let color: Color
    var fillsWidth = false
    @ObservedObject var pointer: PointerTracker
    let action: () -> Void
    @State private var frame: CGRect = .zero

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(color)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(hovered ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { frame = proxy.frame(in: .global) }
                .onChange(of: proxy.frame(in: .global)) { _, new in frame = new }
        })
    }

    /// SwiftUI hover is silent in this never-active app, so the tracked pointer decides.
    private var hovered: Bool {
        guard let location = pointer.location else { return false }
        return frame.contains(location)
    }
}
