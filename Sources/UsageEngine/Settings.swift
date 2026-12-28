import Foundation
import UsageCore

public enum SettingKey {
    public static let warningThreshold = "warningThreshold"
    public static let criticalThreshold = "criticalThreshold"
    public static let usageDisplay = "usageDisplay"
    public static let showResetCountdown = "showResetCountdown"
    public static let showTimeToEmpty = "showTimeToEmpty"
    public static let showDesktopPanel = "showDesktopPanel"
    public static let panelExtended = "panelExtended"
    public static let panelMinimized = "panelMinimized"
    public static let panelHorizontal = "panelHorizontal"
    public static let panelTransparency = "panelTransparency"
    public static let panelOriginX = "desktopPanelOriginX"
    public static let panelOriginY = "desktopPanelOriginY"
    public static let renewClaudeToken = "renewClaudeToken"
    public static let renewOpenAIToken = "renewOpenAIToken"
    public static let checkForUpdates = "checkForUpdates"
    public static let launchAtLogin = "launchAtLogin"
    public static let setupShown = "setupShown"
    public static let holidayDecoration = "holidayDecoration"
    public static let notifyNewReset = "notifyNewReset"

    public static func providerEnabled(_ provider: ProviderID) -> String { "providerEnabled.\(provider.rawValue)" }
    /// Set while gas chose the flag itself; kept out of `rules` so that `setSetting` cannot change it.
    static func providerAutomatic(_ provider: ProviderID) -> String { "providerAutomatic.\(provider.rawValue)" }
}

public enum UsageDisplay: String, Sendable {
    case used, remaining

    public func percent(for limit: UsageLimit) -> Int {
        self == .used ? limit.displayPercent : max(0, 100 - limit.displayPercent)
    }

    public func fraction(for limit: UsageLimit) -> Double {
        let used = min(max(limit.percentUsed, 0), 100) / 100
        return self == .used ? used : 1 - used
    }
}

enum SettingRule {
    case bool(Bool)
    case number(default: Double, range: ClosedRange<Double>, steps: Double)
    case optionalNumber
    case choice(default: String, options: [String])

    var defaultValue: JSONValue {
        switch self {
        case .bool(let value): return .bool(value)
        case .number(let value, _, _): return .number(value)
        case .optionalNumber: return .null
        case .choice(let value, _): return .string(value)
        }
    }

    func validate(_ value: JSONValue) -> JSONValue? {
        switch self {
        case .bool:
            return value.boolValue.map(JSONValue.bool)
        case .number(_, let range, let steps):
            guard let number = value.numberValue, number.isFinite, range.contains(number) else { return nil }
            return .number(min(max((number * steps).rounded() / steps, range.lowerBound), range.upperBound))
        case .optionalNumber:
            if value == .null { return .null }
            guard let number = value.numberValue, number.isFinite, abs(number) < 1_000_000 else { return nil }
            return .number(number)
        case .choice(_, let options):
            guard let text = value.stringValue, options.contains(text) else { return nil }
            return .string(text)
        }
    }
}

/// The engine's settings: one JSON object in `settings.json`, flat keys named as in the Mac app's defaults.
public struct SettingsStore {
    public let fileURL: URL
    public let providers: [ProviderID]
    private var stored: [String: JSONValue]
    private let writer: FileWriter
    private var saveStatus = SaveStatus("settings")

    public init(fileURL: URL, providers: [ProviderID], writer: FileWriter = FileWriter()) {
        self.fileURL = fileURL
        self.providers = providers
        self.writer = writer
        if let data = try? Data(contentsOf: fileURL),
           case .object(let object)? = try? JSONDecoder().decode(JSONValue.self, from: data) {
            stored = object
        } else {
            stored = [:]
        }
    }

    var rules: [String: SettingRule] {
        var rules: [String: SettingRule] = [
            SettingKey.warningThreshold: .number(default: 65, range: 15...100, steps: 1),
            SettingKey.criticalThreshold: .number(default: 85, range: 15...100, steps: 1),
            SettingKey.usageDisplay: .choice(default: UsageDisplay.remaining.rawValue,
                                             options: [UsageDisplay.remaining.rawValue, UsageDisplay.used.rawValue]),
            SettingKey.showResetCountdown: .bool(true),
            SettingKey.showTimeToEmpty: .bool(true),
            SettingKey.showDesktopPanel: .bool(true),
            SettingKey.panelExtended: .bool(false),
            SettingKey.panelMinimized: .bool(false),
            SettingKey.panelHorizontal: .bool(false),
            SettingKey.panelTransparency: .number(default: 0.05, range: 0...1, steps: 20),
            SettingKey.panelOriginX: .optionalNumber,
            SettingKey.panelOriginY: .optionalNumber,
            SettingKey.renewClaudeToken: .bool(true),
            SettingKey.renewOpenAIToken: .bool(true),
            SettingKey.checkForUpdates: .bool(true),
            SettingKey.launchAtLogin: .bool(true),
            SettingKey.setupShown: .bool(false),
            SettingKey.holidayDecoration: .bool(true),
            SettingKey.notifyNewReset: .bool(true)
        ]
        for provider in providers {
            rules[SettingKey.providerEnabled(provider)] = .bool(provider.isEnabledByDefault)
        }
        return rules
    }

    public var knownKeys: [String] { rules.keys.sorted() }

    public func value(_ key: String) -> JSONValue {
        guard let rule = rules[key] else { return stored[key] ?? .null }
        if let raw = stored[key], let valid = rule.validate(raw) { return valid }
        return rule.defaultValue
    }

    /// Every known setting with its current value; unset ones show their default.
    public var values: [String: JSONValue] {
        Dictionary(uniqueKeysWithValues: rules.keys.map { ($0, value($0)) })
    }

    public func bool(_ key: String) -> Bool { value(key).boolValue ?? false }
    public func number(_ key: String) -> Double? { value(key).numberValue }

    public var warningThreshold: Double { number(SettingKey.warningThreshold) ?? 65 }
    public var criticalThreshold: Double { number(SettingKey.criticalThreshold) ?? 85 }
    public var usageDisplay: UsageDisplay { UsageDisplay(rawValue: value(SettingKey.usageDisplay).stringValue ?? "") ?? .remaining }
    public var showsResetCountdown: Bool { bool(SettingKey.showResetCountdown) }
    public var showsTimeToEmpty: Bool { bool(SettingKey.showTimeToEmpty) }
    public var renewsClaudeToken: Bool { bool(SettingKey.renewClaudeToken) }
    public var renewsOpenAIToken: Bool { bool(SettingKey.renewOpenAIToken) }
    public var showsHolidayDecoration: Bool { bool(SettingKey.holidayDecoration) }
    public var tellsAboutNewResets: Bool { bool(SettingKey.notifyNewReset) }

    public func isEnabled(_ provider: ProviderID) -> Bool {
        value(SettingKey.providerEnabled(provider)).boolValue ?? provider.isEnabledByDefault
    }

    public var enabledProviders: [ProviderID] { providers.filter(isEnabled) }

    /// A provider without a stored flag shows its default.
    public var storedProviderFlags: [ProviderID: Bool] {
        var flags: [ProviderID: Bool] = [:]
        for provider in providers { flags[provider] = stored[SettingKey.providerEnabled(provider)]?.boolValue }
        return flags
    }

    public var chosenProviderFlags: [ProviderID: Bool] {
        ProviderSeed.chosen(stored: storedProviderFlags,
                            automatic: Set(providers.filter { stored[SettingKey.providerAutomatic($0)] == .bool(true) }))
    }

    /// Stores what gas chose itself; `set` stores what the user chose.
    public mutating func storeAutomaticProviderFlags(_ flags: [ProviderID: Bool]) {
        let before = stored
        for (provider, enabled) in flags {
            stored[SettingKey.providerEnabled(provider)] = .bool(enabled)
            stored[SettingKey.providerAutomatic(provider)] = .bool(true)
        }
        if stored != before { save() }
    }

    public enum Change: Equatable { case changed, unchanged, rejected }

    /// Writes only valid values of known keys; the last enabled provider cannot be turned off.
    @discardableResult
    public mutating func set(_ key: String, _ newValue: JSONValue) -> Change {
        guard let rule = rules[key], let valid = rule.validate(newValue) else { return .rejected }
        let provider = providers.first { SettingKey.providerEnabled($0) == key }
        if let provider, valid == .bool(false), enabledProviders == [provider] { return .rejected }
        let change: Change = value(key) == valid ? .unchanged : .changed
        // The same value again is still the user's choice, so gas must not change it later.
        guard change == .changed || provider.map({ chosenProviderFlags[$0] == nil }) == true else { return .unchanged }
        stored[key] = valid
        if let provider { stored[SettingKey.providerAutomatic(provider)] = nil }
        save()
        return change
    }

    /// Kept out of `rules` so that `setSetting` cannot change it.
    public var whatsNewSeenRevision: Int? {
        guard let number = stored[WhatsNewNotes.seenKey]?.numberValue, number.isFinite, number >= 0,
              number.rounded() == number, number < 1_000_000 else { return nil }
        return Int(number)
    }

    /// Never lowers the stored revision.
    public mutating func markWhatsNewSeen(_ revision: Int) {
        guard whatsNewSeenRevision.map({ $0 < revision }) ?? true else { return }
        stored[WhatsNewNotes.seenKey] = .number(Double(revision))
        save()
    }

    /// The version "Later" was pressed for; kept out of `rules` so that `setSetting` cannot change it.
    public var skippedUpdateVersion: AppVersion? {
        stored[UpdateSettings.skippedKey]?.stringValue.flatMap(AppVersion.init)
    }

    public mutating func skipUpdate(_ version: AppVersion) {
        stored[UpdateSettings.skippedKey] = .string(version.description)
        save()
    }

    /// True while the values in memory are newer than `settings.json` because a save failed.
    public var needsSave: Bool { saveStatus.failing }

    public mutating func retrySave() {
        if needsSave { save() }
    }

    private mutating func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(JSONValue.object(stored)) else { return }
        saveStatus.record(saved: writer.write(data, to: fileURL))
    }
}

/// The alert flags of `ThresholdEvaluator` and `LowFuelEvaluator`, kept across restarts.
public struct AlertStateStore {
    public let fileURL: URL
    private let writer: FileWriter

    public init(fileURL: URL, writer: FileWriter = FileWriter()) {
        self.fileURL = fileURL
        self.writer = writer
    }

    public func load() -> NotificationState {
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(NotificationState.self, from: data) else { return NotificationState() }
        return state
    }

    /// False when the file could not be written.
    @discardableResult
    public func save(_ state: NotificationState) -> Bool {
        guard let data = try? JSONEncoder().encode(state) else { return true }
        return writer.write(data, to: fileURL)
    }
}
