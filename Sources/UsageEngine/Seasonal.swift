import Foundation
import UsageCore

/// A theme forced for testing out of season; a nil `theme` forces none.
public struct SeasonOverride: Equatable, Sendable {
    public var theme: SeasonalTheme?

    public init(_ theme: SeasonalTheme?) {
        self.theme = theme
    }

    public static func debug(environment: [String: String], isDebug: Bool = ServiceEndpoints.isDebugBuild) -> SeasonOverride? {
        guard isDebug, let value = environment["GAS_DEBUG_THEME"] else { return nil }
        switch value.lowercased() {
        case "christmas": return SeasonOverride(.christmas)
        case "newyear": return SeasonOverride(.newYear)
        case "none": return SeasonOverride(nil)
        default: return nil
        }
    }

    public static func theme(now: Date, calendar: Calendar, override: SeasonOverride?) -> SeasonalTheme? {
        if let override { return override.theme }
        return SeasonalTheme.current(on: now, calendar: calendar)
    }
}
