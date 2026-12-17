import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How far a decoration reaches past each edge of the floating panel, so the screen-edge limit can count it as part of the panel.
public struct PanelOverhang: Equatable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public static let none = PanelOverhang(top: 0, left: 0, bottom: 0, right: 0)

    public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    /// `decoration` is measured from the panel's top-left corner, with y pointing down.
    public init(decoration: CGRect, panelSize: CGSize) {
        self.init(top: max(0, -decoration.minY),
                  left: max(0, -decoration.minX),
                  bottom: max(0, decoration.maxY - panelSize.height),
                  right: max(0, decoration.maxX - panelSize.width))
    }

    /// Screen coordinates, y pointing up. When the panel cannot fit, the top and right edges win.
    public func fit(_ origin: CGPoint, size: CGSize, in visible: CGRect) -> CGPoint {
        CGPoint(x: min(max(origin.x, visible.minX + left), visible.maxX - size.width - right),
                y: min(max(origin.y, visible.minY + bottom), visible.maxY - size.height - top))
    }
}
