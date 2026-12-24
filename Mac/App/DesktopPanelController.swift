import AppKit
import Combine
import SwiftUI
import UsageCore

@MainActor
final class DesktopPanelController: NSObject, NSPopoverDelegate {
    var viewModel: UsageViewModel?
    var setupModel: SetupModel?
    var onQuit: () -> Void = {}
    var onMenuClose: () -> Void = {}

    private var panel: NSPanel?
    // Lazy: a hosting view made before the app finishes launching stops the panel from sizing to its content.
    private lazy var decoration = HolidayDecorationWindow()
    private var moveObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?
    private var themeObserver: AnyCancellable?
    private var spaceObserver: NSObjectProtocol?
    private var appliedScope: PanelSpaceScope?
    private var reportedSize: NSSize?
    private var topRight: NSPoint?
    /// Where the panel sits without the holiday decoration's push; this is what gets saved.
    private var home: NSPoint?
    private var placed: NSPoint?
    private var shownTheme: SeasonalTheme?
    private var settingsWindow: NSWindow?
    private let aboutRequest = AboutRequest()
    private var setupWindow: NSWindow?
    private var whatsNewWindow: NSWindow?
    private var privacyWindow: NSWindow?
    private var setupCloseObserver: NSObjectProtocol?
    private var menuPopover: NSPopover?
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private static let size = NSSize(width: 44, height: 280)
    private static let originXKey = "desktopPanelOriginX"
    private static let originYKey = "desktopPanelOriginY"

    func show() {
        if panel?.isVisible == true {
            panel?.orderFrontRegardless()
            return
        }
        guard let viewModel else { return }
        if panel == nil { panel = makePanel(viewModel: viewModel) }
        guard let panel else { return }
        panel.level = .floating   // re-assert always-on-top each time it's shown
        // The layout reports the content's size, so the panel has it before it is on the screen.
        panel.layoutIfNeeded()
        if topRight != nil { applyReportedSize() }
        let size = reportedSize ?? panel.frame.size
        reportedSize = nil
        positionPanel(panel, size: size)
        panel.orderFrontRegardless()
        decoration.attach(to: panel)
    }

    func hide() {
        if let panel { decoration.detach(from: panel) }
        panel?.orderOut(nil)
    }

    func applySpaceScope() {
        let scope = PanelSpaceScope.current()
        guard let panel, scope != appliedScope else { return }
        appliedScope = scope
        panel.collectionBehavior = scope.collectionBehavior
        if let primary = scopedVisibleFrame, let home {
            place(panel, home: PanelOverhang.none.fit(home, size: panel.frame.size, in: primary), size: panel.frame.size)
        }
        if panel.isVisible {
            // Re-ordering makes WindowServer apply the updated space/full-screen behavior immediately.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
            decoration.attach(to: panel)
        }
    }

    func showForAlert() {
        show()
    }

    func hideAfterAlertIfUnpinned() {
        if !UserDefaults.standard.bool(forKey: "showDesktopPanel") { hide() }
    }

    /// The same dropdown as the menu bar item, anchored to the strip.
    func toggleMenu() {
        guard let viewModel, let panel, let anchor = panel.contentView else { return }
        if let menuPopover, menuPopover.isShown { menuPopover.close(); return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentViewController = NSHostingController(
            rootView: MenuContentView(viewModel: viewModel, resets: viewModel.resets,
                                      onSettings: { [weak self] in self?.openSettings() },
                                      onAbout: { [weak self] in self?.openAbout() },
                                      onSetup: { [weak self] in self?.openSetup() },
                                      onSignIn: { [weak self] in self?.signIn($0) },
                                      onQuit: onQuit))
        NSApp.activate()
        let horizontal = UserDefaults.standard.bool(forKey: DesktopPanelView.horizontalKey)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: horizontal ? .minY : .minX)
        DispatchQueue.main.async {
            NSApp.activate()
            popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
        }
        menuPopover = popover
    }

    // Both: a click can reach the card while the menu fades out, and just after.
    func popoverWillClose(_ notification: Notification) { onMenuClose() }
    func popoverDidClose(_ notification: Notification) { onMenuClose() }

    func openAbout() {
        aboutRequest.ask()
        openSettings()
    }

    func openSettings() {
        guard let viewModel else { return }
        NSApp.activate(ignoringOtherApps: true)
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: PreferencesView(viewModel: viewModel,
                                                                       onSetup: { [weak self] in self?.openSetup() },
                                                                       onProviderOff: { [weak self] in self?.setupModel?.turnedOff($0) },
                                                                       onWhatsNew: { [weak self] in self?.openWhatsNew() },
                                                                       aboutRequest: aboutRequest))
            hosting.sizingOptions = [.minSize]
            let window = NSWindow(contentViewController: hosting)
            window.title = "Settings"
            window.styleMask = [.titled, .closable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(PreferencesView.defaultSize)
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
    }

    func signIn(_ provider: ProviderID) {
        setupModel?.signIn(provider, orSetUp: { [weak self] in self?.openSetup() })
    }

    func openSetup() {
        guard let setupModel else { return }
        NSApp.activate(ignoringOtherApps: true)
        if setupWindow == nil {
            let hosting = NSHostingController(rootView: SetupView(model: setupModel, onDone: { [weak self] in
                self?.setupWindow?.close()
            }))
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "Set up providers"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 500, height: SetupView.height))
            window.center()
            setupCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak setupModel] _ in
                MainActor.assumeIsolated {
                    setupModel?.cancel()
                    if PrivacyNotice.needsShowing { self?.openPrivacy() }
                }
            }
            setupWindow = window
        }
        setupWindow?.setContentSize(NSSize(width: 500, height: SetupView.height))
        setupWindow?.makeKeyAndOrderFront(nil)
        setupWindow?.orderFrontRegardless()
        Task { await setupModel.inspect() }
    }

    func openPrivacy(onClose: @escaping () -> Void = {}) {
        NSApp.activate(ignoringOtherApps: true)
        if let privacyWindow {
            privacyWindow.makeKeyAndOrderFront(nil)
            privacyWindow.orderFrontRegardless()
            return
        }
        let model = PrivacyNoticeModel()
        let hosting = NSHostingController(rootView: PrivacyNoticeView(model: model, onDone: { [weak self] in
            self?.privacyWindow?.close()
        }))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Help improve gas"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        var observer: NSObjectProtocol?
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let observer { NotificationCenter.default.removeObserver(observer) }
                model.save()
                self?.privacyWindow = nil
                onClose()
            }
        }
        privacyWindow = window
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func openWhatsNew() {
        NSApp.activate(ignoringOtherApps: true)
        // A closed window keeps its view state, and Earlier has to start closed.
        if whatsNewWindow?.isVisible != true {
            let onDone: () -> Void = { [weak self] in self?.whatsNewWindow?.close() }
            // Called from inside a layout pass, so the window changes on the next turn.
            let hosting = NSHostingController(rootView: WhatsNewView(onSize: { [weak self] size in
                DispatchQueue.main.async { self?.resizeWhatsNew(to: size) }
            }, onDone: onDone))
            // SwiftUI would resize the window inside AppKit's layout pass, and that crashes the app.
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "What's New"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            // Without `onSize` the view has its natural size; the one in the window takes any size it gets.
            window.setContentSize(NSHostingController(rootView: WhatsNewView(onDone: onDone))
                .sizeThatFits(in: NSSize(width: 320, height: CGFloat.greatestFiniteMagnitude)))
            window.center()
            whatsNewWindow = window
        }
        WhatsNewModel.shared.markSeen()
        whatsNewWindow?.makeKeyAndOrderFront(nil)
        whatsNewWindow?.orderFrontRegardless()
    }

    private func resizeWhatsNew(to size: CGSize) {
        guard let window = whatsNewWindow else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        guard frame.size != window.frame.size else { return }
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true)
    }

    private func makePanel(viewModel: UsageViewModel) -> NSPanel {
        let panel = GlassPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.level = .floating   // always on top of normal windows
        let scope = PanelSpaceScope.current()
        appliedScope = scope
        panel.collectionBehavior = scope.collectionBehavior
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false

        let pointer = PointerTracker()
        let host = TrackingHostingView(rootView: DesktopPanelView(viewModel: viewModel, alerts: viewModel.alerts,
                                                                  resets: viewModel.resets, pointer: pointer,
                                                                  onTap: { [weak self] in self?.toggleMenu() },
                                                                  onDragStart: { [weak self] in self?.beginDrag(after: $0) },
                                                                  onDragMove: { [weak self] in self?.continueDrag() },
                                                                  onSize: { [weak self] in self?.sizeReported($0) }))
        host.tracker = pointer
        // SwiftUI would resize the window inside AppKit's layout pass, and a size that keeps changing there crashes the app.
        host.sizingOptions = []
        panel.acceptsMouseMovedEvents = true
        panel.contentView = host

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] note in
            guard let moved = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { self?.panelMoved(moved) }
        }
        // Async: macOS moves windows of its own after a display change, and the fit has to come after that.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refit() } }
        }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.decorationChanged() }
        }
        themeObserver = HolidayClock.shared.$theme
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.decorationChanged() } }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleActiveSpaceChange() }
        }
        return panel
    }

    private func handleActiveSpaceChange() {
        guard let panel, panel.isVisible, PanelSpaceScope.current() == .allScreens else { return }
        panel.orderFrontRegardless()
    }

    private var scopedVisibleFrame: NSRect? {
        PanelSpaceScope.current() == .mainScreenOnly ? NSScreen.screens.first?.visibleFrame : nil
    }

    private var decorationTheme: SeasonalTheme? {
        guard UserDefaults.standard.object(forKey: HolidaySettings.key) as? Bool ?? true else { return nil }
        return HolidayClock.shared.theme
    }

    private func overhang(for size: NSSize) -> PanelOverhang {
        guard let theme = decorationTheme else { return .none }
        // Whole points, as macOS rounds window origins and a fractional fit would read as a move by someone else.
        return PanelOverhang(decoration: HolidayDecorationView.drawnBounds(theme).integral, panelSize: size)
    }

    private func place(_ panel: NSWindow, home: NSPoint, size: NSSize) {
        place(panel, at: PanelPlacement(home: home, size: size, overhang: overhang(for: size),
                                        in: visibleFrame(for: NSRect(origin: home, size: size))))
    }

    private func place(_ panel: NSWindow, at placement: PanelPlacement) {
        home = placement.home
        topRight = placement.topRight
        // Set before the window moves, so `panelMoved` does not take the change for a move by someone else.
        placed = placement.frame.origin
        shownTheme = decorationTheme
        UserDefaults.standard.set(Double(placement.home.x), forKey: Self.originXKey)
        UserDefaults.standard.set(Double(placement.home.y), forKey: Self.originYKey)
        if panel.frame.size != placement.frame.size {
            panel.setFrame(placement.frame, display: true)
        } else if panel.frame.origin != placement.frame.origin {
            panel.setFrameOrigin(placement.frame.origin)
        }
        decoration.follow(panel)
    }

    private func panelMoved(_ panel: NSWindow) {
        let origin = panel.frame.origin
        if origin != placed {
            home = origin
            placed = origin
            topRight = NSPoint(x: panel.frame.maxX, y: panel.frame.maxY)
            UserDefaults.standard.set(Double(origin.x), forKey: Self.originXKey)
            UserDefaults.standard.set(Double(origin.y), forKey: Self.originYKey)
        }
        decoration.follow(panel)
    }

    private func decorationChanged() {
        guard decorationTheme != shownTheme else { return }
        shownTheme = decorationTheme
        refit()
    }

    private func refit() {
        guard let panel, panel.isVisible, let home else { return }
        place(panel, home: home, size: panel.frame.size)
    }

    private func visibleFrame(for rect: NSRect) -> NSRect? {
        if let primary = scopedVisibleFrame { return primary }
        return (NSScreen.screens.first { $0.visibleFrame.intersects(rect) } ?? NSScreen.main)?.visibleFrame
    }

    /// The drag starts after some movement, so the press point is the pointer minus that movement (screen y points up).
    private func beginDrag(after translation: CGSize) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        dragStart = (NSPoint(x: mouse.x - translation.width, y: mouse.y + translation.height), panel.frame.origin)
    }

    /// Screen coordinates, because the view's own coordinates move with the window.
    private func continueDrag() {
        guard let panel, let dragStart else { return }
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: dragStart.origin.x + mouse.x - dragStart.mouse.x,
                             y: dragStart.origin.y + mouse.y - dragStart.mouse.y)
        let size = panel.frame.size
        let overhang = overhang(for: size)
        if let primary = scopedVisibleFrame {
            origin = overhang.fit(origin, size: size, in: primary)
        } else if overhang != .none,
           let visible = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? panel.screen)?.visibleFrame {
            origin = overhang.fit(origin, size: size, in: visible)
        }
        place(panel, at: PanelPlacement(home: origin, size: size, overhang: overhang, in: nil))
    }

    /// Called from inside a layout pass, so the window changes on the next turn, once, with the latest size.
    private func sizeReported(_ size: CGSize) {
        let scheduled = reportedSize != nil
        reportedSize = NSSize(width: size.width.rounded(), height: size.height.rounded())
        guard !scheduled else { return }
        DispatchQueue.main.async { [weak self] in self?.applyReportedSize() }
    }

    private func applyReportedSize() {
        guard let size = reportedSize else { return }
        reportedSize = nil
        guard let panel, let topRight, size != panel.frame.size else { return }
        let visible = scopedVisibleFrame ?? (panel.screen ?? NSScreen.main)?.visibleFrame
        place(panel, at: PanelPlacement(topRight: topRight, size: size, overhang: overhang(for: size), in: visible))
    }

    private func positionPanel(_ panel: NSPanel, size: NSSize) {
        let defaults = UserDefaults.standard
        let home: NSPoint
        if defaults.object(forKey: Self.originXKey) != nil,
           defaults.object(forKey: Self.originYKey) != nil {
            let origin = NSPoint(x: defaults.double(forKey: Self.originXKey),
                                 y: defaults.double(forKey: Self.originYKey))
            home = clampedOrigin(origin, size: size)
        } else {
            home = defaultOrigin(size: size)
        }
        place(panel, home: home, size: size)
    }

    private func clampedOrigin(_ origin: NSPoint, size: NSSize) -> NSPoint {
        if let primary = scopedVisibleFrame {
            return PanelOverhang.none.fit(origin, size: size, in: primary)
        }
        let rect = NSRect(origin: origin, size: size)
        if let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(rect) }) {
            return PanelOverhang.none.fit(origin, size: size, in: screen.visibleFrame)
        }
        return defaultOrigin(size: size)
    }

    private func defaultOrigin(size: NSSize) -> NSPoint {
        let targetScreen = PanelSpaceScope.current() == .mainScreenOnly ? NSScreen.screens.first : NSScreen.main
        guard let vf = (targetScreen ?? NSScreen.main)?.visibleFrame else { return .zero }
        return NSPoint(x: vf.maxX - size.width - 20,
                       y: vf.maxY - size.height - 20)
    }
}

/// Liquid Glass freezes its backdrop in windows that are not key; this display-only panel
/// reports itself key and main so the glass keeps sampling what is behind it.
class GlassPanel: NSPanel {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
