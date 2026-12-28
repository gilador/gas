import Foundation
import UsageCore

enum ProviderSettings {
    static func key(_ provider: ProviderID) -> String { "providerEnabled.\(provider.rawValue)" }

    /// Set while gas chose the flag itself.
    private static func automaticKey(_ provider: ProviderID) -> String { "providerAutomatic.\(provider.rawValue)" }

    static func isEnabled(_ provider: ProviderID, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key(provider)) as? Bool ?? provider.isEnabledByDefault
    }

    static func chosen(defaults: UserDefaults = .standard) -> [ProviderID: Bool] {
        var stored: [ProviderID: Bool] = [:]
        for provider in ProviderID.displayOrder { stored[provider] = defaults.object(forKey: key(provider)) as? Bool }
        return ProviderSeed.chosen(stored: stored,
                                   automatic: Set(ProviderID.displayOrder.filter { defaults.bool(forKey: automaticKey($0)) }))
    }

    /// Stores what the user chose; gas does not change it later.
    static func setEnabled(_ enabled: Bool, for provider: ProviderID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: automaticKey(provider))
        defaults.set(enabled, forKey: key(provider))
    }

    static func setAutomatic(_ enabled: Bool, for provider: ProviderID, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: automaticKey(provider))
        defaults.set(enabled, forKey: key(provider))
    }

    static let renewClaudeTokenKey = "renewClaudeToken"

    static func renewsClaudeToken(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: renewClaudeTokenKey) as? Bool ?? true
    }

    static let renewOpenAITokenKey = "renewOpenAIToken"

    static func renewsOpenAIToken(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: renewOpenAITokenKey) as? Bool ?? true
    }

    static func enabled(defaults: UserDefaults = .standard) -> [ProviderID] {
        ProviderID.displayOrder.filter { isEnabled($0, defaults: defaults) }
    }

    /// The last enabled provider stays on.
    static func canTurnOff(_ provider: ProviderID) -> Bool {
        isEnabled(provider) && enabled() != [provider]
    }
}
