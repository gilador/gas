import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The floating panel's saved home.
public struct PanelOriginStore {
    public static let xKey = "desktopPanelOriginX"
    public static let yKey = "desktopPanelOriginY"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var saved: CGPoint? {
        guard defaults.object(forKey: Self.xKey) != nil, defaults.object(forKey: Self.yKey) != nil else { return nil }
        return CGPoint(x: defaults.double(forKey: Self.xKey), y: defaults.double(forKey: Self.yKey))
    }

    public func save(_ origin: CGPoint) {
        write(Double(origin.x), forKey: Self.xKey)
        write(Double(origin.y), forKey: Self.yKey)
    }

    // Every write posts a defaults change, even of the same value.
    private func write(_ value: Double, forKey key: String) {
        guard defaults.object(forKey: key) as? Double != value else { return }
        defaults.set(value, forKey: key)
    }
}
