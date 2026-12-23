import AppKit
import Combine
import SwiftUI
import UsageCore

@MainActor
final class DesktopPanelController {
    var viewModel: UsageViewModel?
    var setupModel: SetupModel?

    private var panel: NSPanel?
    // Lazy: a hosting view made before the app finishes launching stops the panel from sizing to its content.
    private lazy var decoration = HolidayDecorationWindow()
    private var moveObserver: NSObjectProtocol?
    private var resizeObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?
    private var themeObserver: AnyCancellable?
    private var spaceObserver: NSObjectProtocol?
    private var appliedScope: PanelSpaceScope?
    private var topRight: NSPoint?
    /// Where the panel sits without the holiday decoration's push; this is what gets saved.
    private var home: NSPoint?
    private var placed: NSPoint?
    private var shownTheme: SeasonalTheme?
    private var settingsWindow: NSWindow?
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
        panel.layoutIfNeeded()
        if let content = panel.contentView {
            let fitting = content.fittingSize
            if fitting.width > 0, fitting.height > 0 {
                panel.setContentSize(fitting)
            }
        }
        positionPanel(panel)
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
            place(panel, home: PanelOverhang.none.fit(home, size: panel.frame.size, in: primary), in: primary)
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
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentViewController = NSHostingController(
            rootView: MenuContentView(viewModel: viewModel,
                                      onSettings: { [weak self] in self?.openSettings() },
                                      onSetup: { [weak self] in self?.openSetup() },
                                      onSignIn: { [weak self] in self?.signIn($0) }))
        NSApp.activate()
        let horizontal = UserDefaults.standard.bool(forKey: DesktopPanelView.horizontalKey)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: horizontal ? .minY : .minX)
        DispatchQueue.main.async {
            NSApp.activate()
            popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
        }
        menuPopover = popover
    }

    func openSettings() {
        guard let viewModel else { return }
        NSApp.activate(ignoringOtherApps: true)
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: PreferencesView(viewModel: viewModel,
                                                                       onSetup: { [weak self] in self?.openSetup() },
                                                                       onWhatsNew: { [weak self] in self?.openWhatsNew() }))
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
            window.setContentSize(NSSize(width: 500, height: SetupView.height(rows: SetupView.shownProviders().count)))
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
        setupWindow?.setContentSize(NSSize(width: 500, height: SetupView.height(rows: SetupView.shownProviders().count)))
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
        if whatsNewWindow == nil {
            let hosting = NSHostingController(rootView: WhatsNewView(onDone: { [weak self] in
                self?.whatsNewWindow?.close()
            }))
            let window = NSWindow(contentViewController: hosting)
            window.title = "What's New"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            whatsNewWindow = window
        }
        WhatsNewModel.shared.markSeen()
        whatsNewWindow?.makeKeyAndOrderFront(nil)
        whatsNewWindow?.orderFrontRegardless()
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
        let host = TrackingHostingView(rootView: DesktopPanelView(viewModel: viewModel, alerts: viewModel.alerts, pointer: pointer,
                                                                  onTap: { [weak self] in self?.toggleMenu() },
                                                                  onDragStart: { [weak self] in self?.beginDrag(after: $0) },
                                                                  onDragMove: { [weak self] in self?.continueDrag() }))
        host.tracker = pointer
        // Borderless NSPanel only tracks SwiftUI content size with bounds sizing options.
        host.sizingOptions = [.minSize, .intrinsicContentSize, .maxSize]
        panel.acceptsMouseMovedEvents = true
        panel.contentView = host

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] note in
            guard let moved = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { self?.panelMoved(moved) }
        }
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.keepTopRight()
                if let panel = self?.panel { self?.decoration.follow(panel) }
            }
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

    private func place(_ panel: NSWindow, home: NSPoint, in visible: NSRect?) {
        let size = panel.frame.size
        self.home = home
        topRight = NSPoint(x: home.x + size.width, y: home.y + size.height)
        shownTheme = decorationTheme
        UserDefaults.standard.set(Double(home.x), forKey: Self.originXKey)
        UserDefaults.standard.set(Double(home.y), forKey: Self.originYKey)
        let overhang = overhang(for: size)
        var origin = home
        if overhang != .none, let visible { origin = overhang.fit(home, size: size, in: visible) }
        placed = origin
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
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
        place(panel, home: home, in: visibleFrame(for: NSRect(origin: home, size: panel.frame.size)))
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
        let overhang = overhang(for: panel.frame.size)
        if let primary = scopedVisibleFrame {
            origin = overhang.fit(origin, size: panel.frame.size, in: primary)
        } else if overhang != .none,
           let visible = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? panel.screen)?.visibleFrame {
            origin = overhang.fit(origin, size: panel.frame.size, in: visible)
        }
        place(panel, home: origin, in: nil)
    }

    /// AppKit keeps the bottom-left corner when the content changes size; a layout flip keeps the top-right one,
    /// where the top and right edge bands meet, so the panel stays under the pointer.
    private func keepTopRight() {
        guard let panel, let topRight else { return }
        let size = panel.frame.size
        var origin = NSPoint(x: topRight.x - size.width, y: topRight.y - size.height)
        let visible = scopedVisibleFrame ?? (panel.screen ?? NSScreen.main)?.visibleFrame
        if let visible { origin = PanelOverhang.none.fit(origin, size: size, in: visible) }
        place(panel, home: origin, in: visible)
    }

    private func positionPanel(_ panel: NSPanel) {
        let size = panel.frame.size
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
        place(panel, home: home, in: visibleFrame(for: NSRect(origin: home, size: size)))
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
final class GlassPanel: NSPanel {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
