import AppKit
import SwiftUI
import UsageCore

enum HolidaySettings {
    static let key = "holidayDecoration"
}

@MainActor
final class HolidayClock: ObservableObject {
    static let shared = HolidayClock()

    @Published private(set) var theme: SeasonalTheme?
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    #if DEBUG
    private static let forced: SeasonalTheme?? = ProcessInfo.processInfo.environment["GAS_DEBUG_THEME"].map {
        switch $0.lowercased() {
        case "christmas": return .christmas
        case "newyear": return .newYear
        default: return nil
        }
    }
    #else
    private static let forced: SeasonalTheme?? = nil
    #endif

    private init() {
        let names: [(NotificationCenter, Notification.Name)] = [
            (.default, .NSCalendarDayChanged),
            (.default, .NSSystemTimeZoneDidChange),
            (.default, .NSSystemClockDidChange),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
        ]
        for (center, name) in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
            observers.append((center, token))
        }
        update()
    }

    private func update() {
        let now = Date()
        let calendar = Calendar.autoupdatingCurrent
        let next = Self.forced ?? SeasonalTheme.current(on: now, calendar: calendar)
        if next != theme { theme = next }
        timer?.invalidate()
        let timer = Timer(fire: SeasonalTheme.nextChange(after: now, calendar: calendar), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

/// A window of its own, so the hat can stick out past the panel without changing the panel's frame.
struct HolidayDecorationView: View {
    static let canvas = CGSize(width: 64, height: 56)
    static let anchor = CGPoint(x: 24, y: 36)
    private static let hatWidth: CGFloat = 29
    private static let tilt = Angle.degrees(-20)

    @ObservedObject private var clock = HolidayClock.shared
    @AppStorage(HolidaySettings.key) private var enabled = true
    @AppStorage(DesktopPanelView.horizontalKey) private var horizontal = false
    @AppStorage("panelTransparency") private var panelTransparency = 0.05
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            if enabled, let theme = clock.theme {
                decoration(theme, scale: horizontal ? 0.8 : 1)
                    .opacity(1 - 0.9 * panelTransparency)
            }
        }
        .frame(width: Self.canvas.width, height: Self.canvas.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func point(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat) -> CGPoint {
        CGPoint(x: Self.anchor.x + x * scale, y: Self.anchor.y + y * scale)
    }

    @ViewBuilder
    private func decoration(_ theme: SeasonalTheme, scale: CGFloat) -> some View {
        let width = Self.hatWidth * scale
        let height = width * 0.92
        let brim = point(5, 1, scale)
        let gold = NSColor(red: 1.0, green: 0.84, blue: 0.30, alpha: 1)
        let pink = NSColor(red: 1.0, green: 0.45, blue: 0.72, alpha: 1)
        let teal = NSColor(red: 0.25, green: 0.88, blue: 0.82, alpha: 1)
        ZStack(alignment: .topLeading) {
            if theme == .newYear {
                confetti(scale)
            }
            Group {
                if theme == .christmas { SantaHat() } else { PartyHat() }
            }
            .frame(width: width, height: height)
            .rotationEffect(Self.tilt, anchor: UnitPoint(x: 0.5, y: 0.86))
            .position(x: brim.x, y: brim.y - height * 0.36)
            sparkle(theme == .christmas ? gold : pink, at: point(22, -24, scale), size: 7.5 * scale, phase: 0)
            sparkle(theme == .christmas ? gold : teal, at: point(27, -8, scale), size: 5.5 * scale, phase: 0.9)
            sparkle(gold, at: point(-11, 12, scale), size: 6 * scale, phase: 1.7)
        }
    }

    private func sparkle(_ color: NSColor, at center: CGPoint, size: CGFloat, phase: Double) -> some View {
        Twinkle(color: color, phase: phase, animated: !reduceMotion)
            .frame(width: size, height: size)
            .position(center)
    }

    private func confetti(_ scale: CGFloat) -> some View {
        let dots: [(CGFloat, CGFloat, Color)] = [
            (-8, -16, Color(red: 0.25, green: 0.88, blue: 0.82)),
            (14, -29, Color(red: 1.0, green: 0.84, blue: 0.30)),
            (28, -19, Color(red: 1.0, green: 0.45, blue: 0.72)),
            (-16, 3, Color(red: 0.62, green: 0.46, blue: 1.0)),
            (20, 2, Color(red: 1.0, green: 0.84, blue: 0.30)),
        ]
        return ForEach(Array(dots.enumerated()), id: \.offset) { _, dot in
            Circle().fill(dot.2)
                .frame(width: 2.5 * scale, height: 2.5 * scale)
                .position(point(dot.0, dot.1, scale))
        }
    }
}

/// Core Animation runs the twinkle outside the app, so it costs gas no redraws.
private struct Twinkle: NSViewRepresentable {
    let color: NSColor
    let phase: Double
    let animated: Bool

    func makeNSView(context: Context) -> TwinkleView { TwinkleView() }

    func updateNSView(_ view: TwinkleView, context: Context) {
        view.configure(color: color, phase: phase, animated: animated)
    }
}

final class TwinkleView: NSView {
    private static let period: CFTimeInterval = 2.6
    private let star = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(star)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        star.frame = bounds
        star.path = Sparkle().path(in: bounds).cgPath
    }

    func configure(color: NSColor, phase: Double, animated: Bool) {
        star.fillColor = color.cgColor
        star.strokeColor = color.shadow(withLevel: 0.35)?.cgColor
        star.lineWidth = 0.5
        star.shadowColor = color.cgColor
        star.shadowOpacity = 0.8
        star.shadowRadius = 1.5
        star.shadowOffset = .zero
        guard animated else {
            star.removeAnimation(forKey: "twinkle")
            return
        }
        guard star.animation(forKey: "twinkle") == nil else { return }
        let twinkle = CAKeyframeAnimation(keyPath: "opacity")
        twinkle.values = [1, 0.2, 1]
        twinkle.keyTimes = [0, 0.5, 1]
        twinkle.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        twinkle.duration = Self.period
        twinkle.repeatCount = .infinity
        twinkle.timeOffset = phase
        twinkle.isRemovedOnCompletion = false
        star.add(twinkle, forKey: "twinkle")
    }
}

@MainActor
final class HolidayDecorationWindow {
    private let window: NSPanel

    init() {
        window = NSPanel(contentRect: NSRect(origin: .zero, size: HolidayDecorationView.canvas),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: HolidayDecorationView().environment(\.colorScheme, .dark))
        host.sizingOptions = []
        window.contentView = host
    }

    func attach(to panel: NSWindow) {
        follow(panel)
        if window.parent !== panel { panel.addChildWindow(window, ordered: .above) }
        window.orderFront(nil)
    }

    func detach(from panel: NSWindow) {
        panel.removeChildWindow(window)
        window.orderOut(nil)
    }

    func follow(_ panel: NSWindow) {
        let canvas = HolidayDecorationView.canvas
        let anchor = HolidayDecorationView.anchor
        let origin = NSPoint(x: panel.frame.minX - anchor.x, y: panel.frame.maxY + anchor.y - canvas.height)
        if window.frame.origin != origin { window.setFrameOrigin(origin) }
    }
}
