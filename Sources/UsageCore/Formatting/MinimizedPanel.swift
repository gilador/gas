import Foundation

/// The floating panel's layout from its settings; Double bars has no effect while the panel is minimized.
public struct PanelMode: Equatable, Sendable {
    public let minimized: Bool
    public let extended: Bool

    public init(minimized: Bool, doubleBars: Bool) {
        self.minimized = minimized
        extended = doubleBars && !minimized
    }

    public var pillHelp: String { minimized ? "Click to show bars" : "Click to minimize" }
}

/// The number a minimized panel shows: the time left while the provider runs low, as in the menu bar, else the percent.
public struct MinimizedNumber: Equatable, Sendable {
    public let text: String
    public let lowFuel: Bool

    public init(percentText: String, lowFuelTime: Date?, now: Date) {
        if let lowFuelTime, lowFuelTime > now {
            text = UsageForecast.text(until: lowFuelTime, now: now)
            lowFuel = true
        } else {
            text = percentText
            lowFuel = false
        }
    }
}
