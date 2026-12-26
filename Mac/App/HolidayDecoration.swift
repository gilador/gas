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
    private static let tiltPivot = UnitPoint(x: 0.5, y: 0.86)
    private static let scale: CGFloat = 0.8
    private static let confettiSize: CGFloat = 2.5
    private static let gold = NSColor(red: 1.0, green: 0.84, blue: 0.30, alpha: 1)
    private static let pink = NSColor(red: 1.0, green: 0.45, blue: 0.72, alpha: 1)
    private static let teal = NSColor(red: 0.25, green: 0.88, blue: 0.82, alpha: 1)
    private static let confettiDots: [(CGFloat, CGFloat, Color)] = [
        (-8, -16, Color(red: 0.25, green: 0.88, blue: 0.82)),
        (14, -29, Color(red: 1.0, green: 0.84, blue: 0.30)),
        (28, -19, Color(red: 1.0, green: 0.45, blue: 0.72)),
        (-16, 3, Color(red: 0.62, green: 0.46, blue: 1.0)),
        (20, 2, Color(red: 1.0, green: 0.84, blue: 0.30)),
    ]

    @ObservedObject private var clock = HolidayClock.shared
    @AppStorage(HolidaySettings.key) private var enabled = true
    @AppStorage("panelTransparency") private var panelTransparency = 0.05
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            if enabled, let theme = clock.theme {
                decoration(theme)
                    .opacity(1 - 0.9 * panelTransparency)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("panel.holiday")
                    .accessibilityHidden(!DemoMode.isOn)
            }
        }
        .frame(width: Self.canvas.width, height: Self.canvas.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// Everything the theme draws, from the panel's top-left corner with y pointing down.
    static func drawnBounds(_ theme: SeasonalTheme) -> CGRect {
        let hat = hatFrame()
        let pivot = CGPoint(x: hat.minX + hat.width * tiltPivot.x, y: hat.minY + hat.height * tiltPivot.y)
        let tilted = CGAffineTransform(translationX: pivot.x, y: pivot.y)
            .rotated(by: tilt.radians)
            .translatedBy(x: -pivot.x, y: -pivot.y)
        let outline = theme == .christmas ? SantaHat.outline(in: hat) : PartyHat.outline(in: hat)
        var bounds = outline.applying(tilted).cgPath.boundingBoxOfPath
            .insetBy(dx: -HatShadow.radius, dy: -HatShadow.radius)
        for spot in sparkles(theme) {
            bounds = bounds.union(square(at: spot.center, size: spot.size).insetBy(dx: -TwinkleView.glow, dy: -TwinkleView.glow))
        }
        if theme == .newYear {
            for dot in confettiDots {
                bounds = bounds.union(square(at: point(dot.0, dot.1), size: confettiSize * scale))
            }
        }
        return bounds.offsetBy(dx: -anchor.x, dy: -anchor.y)
    }

    private static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: anchor.x + x * scale, y: anchor.y + y * scale)
    }

    private static func square(at center: CGPoint, size: CGFloat) -> CGRect {
        CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
    }

    private static func hatFrame() -> CGRect {
        let width = hatWidth * scale
        let height = width * 0.92
        let brim = point(5, 1)
        return CGRect(x: brim.x - width / 2, y: brim.y - height * 0.36 - height / 2, width: width, height: height)
    }

    private static func sparkles(_ theme: SeasonalTheme) -> [(color: NSColor, center: CGPoint, size: CGFloat, phase: Double)] {
        [(theme == .christmas ? gold : pink, point(22, -24), 7.5 * scale, 0),
         (theme == .christmas ? gold : teal, point(27, -8), 5.5 * scale, 0.9),
         (gold, point(-11, 12), 6 * scale, 1.7)]
    }

    @ViewBuilder
    private func decoration(_ theme: SeasonalTheme) -> some View {
        let hat = Self.hatFrame()
        ZStack(alignment: .topLeading) {
            if theme == .newYear {
                confetti()
            }
            Group {
                if theme == .christmas { SantaHat() } else { PartyHat() }
            }
            .frame(width: hat.width, height: hat.height)
            .rotationEffect(Self.tilt, anchor: Self.tiltPivot)
            .position(x: hat.midX, y: hat.midY)
            ForEach(Array(Self.sparkles(theme).enumerated()), id: \.offset) { _, spot in
                sparkle(spot.color, at: spot.center, size: spot.size, phase: spot.phase)
            }
        }
    }

    private func sparkle(_ color: NSColor, at center: CGPoint, size: CGFloat, phase: Double) -> some View {
        Twinkle(color: color, phase: phase, animated: !reduceMotion)
            .frame(width: size, height: size)
            .position(center)
    }

    private func confetti() -> some View {
        ForEach(Array(Self.confettiDots.enumerated()), id: \.offset) { _, dot in
            Circle().fill(dot.2)
                .frame(width: Self.confettiSize * Self.scale, height: Self.confettiSize * Self.scale)
                .position(Self.point(dot.0, dot.1))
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
    static let glow: CGFloat = 1.5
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
        star.shadowRadius = Self.glow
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
        window = PinnedPanel(contentRect: NSRect(origin: .zero, size: HolidayDecorationView.canvas),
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

/// macOS pushes a window that pokes above the visible frame back down, which would drop the hat onto the panel.
private final class PinnedPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
