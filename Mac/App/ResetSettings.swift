import Foundation

enum ResetSettings {
    static let key = "notifyNewReset"

    static func tellsAboutNew(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}
