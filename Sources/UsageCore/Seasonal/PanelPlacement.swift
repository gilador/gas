import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the floating panel goes: its home without the decoration's push, and the frame the push gives. Screen coordinates, y pointing up.
public struct PanelPlacement: Equatable, Sendable {
    public let home: CGPoint
    public let frame: CGRect

    public var topRight: CGPoint { CGPoint(x: home.x + frame.width, y: home.y + frame.height) }

    /// Only a decoration limits a given home, because a plain panel may be dragged past the screen edge.
    public init(home: CGPoint, size: CGSize, overhang: PanelOverhang, in visible: CGRect?) {
        var origin = home
        if overhang != .none, let visible { origin = overhang.fit(home, size: size, in: visible) }
        self.home = home
        frame = CGRect(origin: origin, size: size)
    }

    /// A new size keeps the top-right corner, where the top and right edge bands meet, so the panel stays under the pointer.
    public init(topRight: CGPoint, size: CGSize, overhang: PanelOverhang, in visible: CGRect?) {
        var home = CGPoint(x: topRight.x - size.width, y: topRight.y - size.height)
        if let visible { home = PanelOverhang.none.fit(home, size: size, in: visible) }
        self.init(home: home, size: size, overhang: overhang, in: visible)
    }
}
