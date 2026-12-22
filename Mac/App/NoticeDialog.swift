import AppKit
import SwiftUI
import UsageCore

struct DialogNotice: Identifiable {
    enum Kind: Int { case critical, reset }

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

    var symbol: String {
        switch kind {
        case .critical: return "exclamationmark.triangle.fill"
        case .reset: return "arrow.triangle.2.circlepath"
        }
    }

    var accent: Color {
        switch kind {
        case .critical: return LimitPalette.critical
        case .reset: return LimitPalette.healthy
        }
    }
}

/// Shows notices in one card, a section per kind. A normal window: `runModal()` would hold the main queue, and every refresh with it.
@MainActor
final class NoticeDialogPresenter {
    private var notices: [DialogNotice] = []
    private var panel: NSPanel?
    private var host: TrackingHostingView<NoticeDialogView>?
    private let pointer = PointerTracker()

    func show(_ notice: DialogNotice) {
        notices.removeAll { $0.kind == notice.kind }
        notices.append(notice)
        notices.sort { $0.kind.rawValue < $1.kind.rawValue }
        let view = NoticeDialogView(notices: notices, pointer: pointer, onClose: { [weak self] in self?.close() })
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
        notices = []
        pointer.location = nil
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

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown || event.type == .keyUp { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool { false }
}

struct NoticeDialogView: View {
    let notices: [DialogNotice]
    @ObservedObject var pointer: PointerTracker
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false
    @State private var buttonFrame: CGRect = .zero

    var body: some View {
        let shown = entered || reduceMotion
        VStack(spacing: 14) {
            ForEach(notices) { notice in
                if notice.id != notices.first?.id {
                    Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
                }
                section(notice)
            }
            button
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

    private func section(_ notice: DialogNotice) -> some View {
        VStack(spacing: 6) {
            Image(systemName: notice.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(notice.accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(notice.accent.opacity(0.18)))
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(notice.title)
                .font(.system(size: 15, weight: .semibold))
            Text(notice.body)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private var button: some View {
        Button(action: onClose) {
            Text("Copy that")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(notices.count == 1 ? notices[0].accent : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(buttonHovered ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { buttonFrame = proxy.frame(in: .global) }
                .onChange(of: proxy.frame(in: .global)) { _, frame in buttonFrame = frame }
        })
    }

    /// SwiftUI hover is silent in this never-active app, so the tracked pointer decides.
    private var buttonHovered: Bool {
        guard let location = pointer.location else { return false }
        return buttonFrame.contains(location)
    }
}
