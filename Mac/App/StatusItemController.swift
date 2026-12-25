import AppKit
import SwiftUI
import UsageCore

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private static let autosaveName = "gas"
    private static let positionKey = "NSStatusItem Preferred Position \(autosaveName)"
    /// Points from the right edge; small values keep the item next to the clock when the bar is crowded.
    private static let defaultPosition = 120

    private let viewModel: UsageViewModel
    private let onSettings: () -> Void
    private let onAbout: () -> Void
    private let onSetup: () -> Void
    private let onSignIn: (ProviderID) -> Void
    private let onQuit: () -> Void
    private let onMenuClose: () -> Void
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?

    init(viewModel: UsageViewModel, onSettings: @escaping () -> Void, onAbout: @escaping () -> Void,
         onSetup: @escaping () -> Void,
         onSignIn: @escaping (ProviderID) -> Void, onQuit: @escaping () -> Void,
         onMenuClose: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onSettings = onSettings
        self.onAbout = onAbout
        self.onSetup = onSetup
        self.onSignIn = onSignIn
        self.onQuit = onQuit
        self.onMenuClose = onMenuClose
        super.init()
        if UserDefaults.standard.object(forKey: Self.positionKey) == nil {
            UserDefaults.standard.set(Self.defaultPosition, forKey: Self.positionKey)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.autosaveName
        item.behavior = [.removalAllowed]
        if let button = item.button {
            let host = NSHostingView(rootView: MenuBarLabelView(viewModel: viewModel))
            host.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                host.topAnchor.constraint(equalTo: button.topAnchor),
                host.bottomAnchor.constraint(equalTo: button.bottomAnchor)
            ])
            button.setAccessibilityIdentifier("gas.menubar")
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        statusItem = item
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if let popover, popover.isShown { popover.close(); return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(
            rootView: MenuContentView(viewModel: viewModel, resets: viewModel.resets, onSettings: onSettings,
                                      onAbout: onAbout, onSetup: onSetup, onSignIn: onSignIn, onQuit: onQuit))
        popover.contentViewController?.view.setAccessibilityIdentifier("popup")
        AnalyticsService.shared.recordMenuOpen()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        DispatchQueue.main.async {
            NSApp.activate()
            popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
        }
        self.popover = popover
    }

    // Both: a click can reach the card while the menu fades out, and just after.
    func popoverWillClose(_ notification: Notification) { onMenuClose() }
    func popoverDidClose(_ notification: Notification) { onMenuClose() }
}
