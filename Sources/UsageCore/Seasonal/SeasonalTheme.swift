import Foundation

public enum SeasonalTheme: String, Codable, Sendable {
    case christmas
    case newYear

    public static func current(on date: Date, calendar: Calendar) -> SeasonalTheme? {
        let day = calendar.dateComponents([.month, .day], from: date)
        switch (day.month, day.day) {
        case (12, 31), (1, 1): return .newYear
        case (12, let d?) where d >= 17: return .christmas
        default: return nil
        }
    }

    /// The theme can only change at a local midnight.
    public static func nextChange(after date: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: today) ?? date.addingTimeInterval(86_400)
    }
}
