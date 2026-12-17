import AppKit
import SwiftUI
import UsageCore

/// Scrolls the Settings page to a section and follows which section it shows, through the page's NSScrollView.
@MainActor
final class SettingsScroller: ObservableObject {
    @Published private(set) var highlighted = SettingsSection.general

    private var highlight = SectionHighlight(SettingsSection.allCases)
    private var headers: [SettingsSection: NSView] = [:]
    private weak var scrollView: NSScrollView?
    private var observers: [NSObjectProtocol] = []
    private var layoutChanged = false
    private var lastPageSize: [CGSize] = []
    private var runningScroll: UUID?
    private static let scrollDuration = 0.3
    private static let gapAboveHeader: CGFloat = 20

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func scroll(to section: SettingsSection, animated: Bool) {
        highlight.click(section)
        update()
        guard let scrollView, let top = top(of: section) else { return }
        let clip = scrollView.contentView
        var target = clip.bounds
        target.origin.y = top - scrollView.contentInsets.top - Self.gapAboveHeader
        target = clip.constrainBoundsRect(target)
        let id = UUID()
        runningScroll = id
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? Self.scrollDuration : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            clip.animator().setBoundsOrigin(target.origin)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.runningScroll == id else { return }
                self.runningScroll = nil
                scrollView.reflectScrolledClipView(clip)
            }
        }
    }

    fileprivate func add(_ header: NSView, for section: SettingsSection) {
        headers[section] = header
        if let found = header.enclosingScrollView, found !== scrollView { follow(found) }
    }

    private func follow(_ scrollView: NSScrollView) {
        observers.forEach(NotificationCenter.default.removeObserver)
        self.scrollView = scrollView
        lastPageSize = pageSize
        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        scrollView.documentView?.postsFrameChangedNotifications = true
        observers = [
            observe(NSView.boundsDidChangeNotification, of: clip) { $0.pageMoved() },
            observe(NSView.frameDidChangeNotification, of: clip) { $0.pageResized() },
            observe(NSView.frameDidChangeNotification, of: scrollView.documentView) { $0.pageResized() },
            observe(NSScrollView.willStartLiveScrollNotification, of: scrollView) { $0.stopScroll() },
            observe(NSScrollView.didLiveScrollNotification, of: scrollView) { $0.scrolledByHand() },
        ]
    }

    private func observe(_ name: Notification.Name, of object: NSView?,
                         _ handle: @escaping @MainActor (SettingsScroller) -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { handle(self) }
            }
        }
    }

    private func pageMoved() {
        if pageSize != lastPageSize { pageResized() }
        if runningScroll == nil, !layoutChanged { highlight.scrolledByHand() }
        update()
    }

    /// Resizing can move the page too, which is not a scroll by hand.
    private func pageResized() {
        lastPageSize = pageSize
        guard !layoutChanged else { return }
        layoutChanged = true
        DispatchQueue.main.async { [weak self] in
            self?.layoutChanged = false
            self?.update()
        }
    }

    private func scrolledByHand() {
        stopScroll()
        highlight.scrolledByHand()
        update()
    }

    private func stopScroll() {
        guard runningScroll != nil, let clip = scrollView?.contentView else { return }
        runningScroll = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            clip.animator().setBoundsOrigin(clip.bounds.origin)
        }
    }

    private func update() {
        guard let current = highlight.current(on: page), current != highlighted else { return }
        highlighted = current
    }

    private var pageSize: [CGSize] {
        [scrollView?.contentView.frame.size ?? .zero, scrollView?.documentView?.frame.size ?? .zero]
    }

    private var page: ScrollPage<SettingsSection> {
        guard let scrollView else { return ScrollPage(tops: [:], offset: 0, viewport: 0, content: 0) }
        let insets = scrollView.contentInsets
        let visible = scrollView.contentView.bounds
        let tops = SettingsSection.allCases.compactMap { section in top(of: section).map { (section, Double($0)) } }
        return ScrollPage(tops: Dictionary(uniqueKeysWithValues: tops),
                          offset: visible.minY + insets.top,
                          viewport: visible.height - insets.top - insets.bottom,
                          content: Double(scrollView.documentView?.frame.height ?? 0))
    }

    private func top(of section: SettingsSection) -> CGFloat? {
        guard let header = headers[section], header.window != nil,
              let document = scrollView?.documentView else { return nil }
        return header.convert(header.bounds, to: document).minY
    }
}

/// Marks a section's header, so the scroller can find it.
struct SettingsSectionMarker: NSViewRepresentable {
    let section: SettingsSection
    let scroller: SettingsScroller

    func makeNSView(context: Context) -> NSView {
        MarkerView(section: section, scroller: scroller)
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class MarkerView: NSView {
        private let section: SettingsSection
        private weak var scroller: SettingsScroller?

        init(section: SettingsSection, scroller: SettingsScroller) {
            self.section = section
            self.scroller = scroller
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { scroller?.add(self, for: section) }
        }
    }
}
