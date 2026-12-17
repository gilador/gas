import Foundation

enum TimeToEmptySettings {
    static let key = "showTimeToEmpty"

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}
