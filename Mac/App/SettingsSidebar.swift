import AppKit
import SwiftUI

struct SettingsSidebar: View {
    @ObservedObject var scroller: SettingsScroller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 170

    var body: some View {
        List(SettingsSection.allCases, selection: Binding(get: { scroller.highlighted }, set: { open($0) })) { section in
            Label(section.title, systemImage: section.symbol)
                .accessibilityIdentifier("settings.sidebar.\(section.rawValue)")
                .background {
                    if section == scroller.highlighted { SelectedRowClick { open(section) } }
                }
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Settings sections")
        .frame(width: Self.width)
    }

    private func open(_ section: SettingsSection) {
        scroller.scroll(to: section, animated: !reduceMotion)
    }
}

/// A List doesn't report a click on its selected row, and a tap gesture would keep the keyboard focus from the list.
private struct SelectedRowClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> ClickView { ClickView() }

    func updateNSView(_ view: ClickView, context: Context) { view.action = action }

    final class ClickView: NSView {
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                self?.handle(event)
                return event
            }
        }

        deinit { stop() }

        private func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) {
            guard let window, event.window === window, let row else { return }
            if row.bounds.contains(row.convert(event.locationInWindow, from: nil)) { action() }
        }

        private var row: NSTableRowView? {
            var view = superview
            while let current = view, !(current is NSTableRowView) { view = current.superview }
            return view as? NSTableRowView
        }
    }
}
