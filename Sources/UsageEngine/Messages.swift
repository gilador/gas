import Foundation
import UsageCore

public enum EngineProtocol {
    public static let version = 1
}

public struct HelloMessage: Codable, Equatable, Sendable {
    public var type = "hello"
    public var `protocol`: Int
    public var engineVersion: String
    public var platform: String

    public init(protocol: Int = EngineProtocol.version, engineVersion: String, platform: String) {
        self.protocol = `protocol`
        self.engineVersion = engineVersion
        self.platform = platform
    }
}

public struct NotifyMessage: Codable, Equatable, Sendable {
    public enum Level: String, Codable, Sendable { case warning, critical, lowFuel, reset }

    public var type = "notify"
    public var id: String
    public var provider: String
    public var title: String
    public var body: String
    public var level: Level

    public init(id: String, provider: String, title: String, body: String, level: Level) {
        self.id = id
        self.provider = provider
        self.title = title
        self.body = body
        self.level = level
    }
}

public struct DiagnosticsMessage: Codable, Equatable, Sendable {
    public var type = "diagnostics"
    public var text: String

    public init(text: String) {
        self.text = text
    }
}

public struct StateMessage: Codable, Equatable, Sendable {
    public var type = "state"
    public var generatedAt: Date
    public var loading: Bool
    public var providers: [ProviderState]
    public var availableProviders: [AvailableProvider]
    public var footerText: String?
    public var tray: TrayState
    public var settings: [String: JSONValue]
    public var refresh: RefreshState
    public var alerts: AlertsState
    public var setup: SetupBlock?
    public var firstRun: FirstRunState?
    public var whatsNew: WhatsNewState
    public var update: UpdateState
    public var panel: FloatingPanelState
}

public struct FloatingPanelState: Codable, Equatable, Sendable {
    public var seasonalTheme: SeasonalTheme?
}

public struct UpdateState: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case idle, checking, upToDate, checkFailed, available, downloading, installing, failed
    }

    public var phase: Phase
    public var version: String?
    public var dot: Bool
    public var banner: UpdateBanner?
    public var statusText: String
    public var checkLabel: String
    public var checkEnabled: Bool
    public var installLabel: String?
    public var releasePageUrl: String
}

public struct UpdateBanner: Codable, Equatable, Sendable {
    public enum Tone: String, Codable, Sendable { case normal, warning }

    public var text: String
    public var tone: Tone
    public var busy: Bool
    public var buttons: [UpdateButton]
}

public struct UpdateButton: Codable, Equatable, Sendable {
    public enum Style: String, Codable, Sendable { case primary, secondary }

    public var id: String
    public var label: String
    public var style: Style
}

public struct SetupBlock: Codable, Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var doneLabel: String
    public var rows: [SetupRow]
    public var busy: Bool
    public var needsAttention: Bool
    public var openRequest: Int
}

public struct SetupRow: Codable, Equatable, Sendable {
    public enum Tone: String, Codable, Sendable { case normal, ready, muted }

    public var provider: String
    public var name: String
    public var kind: String
    public var title: String
    public var statusText: String
    public var tone: Tone
    public var busy: Bool
    public var needsAttention: Bool
    public var buttons: [SetupButton]
    public var installPageUrl: String?
}

public struct SetupButton: Codable, Equatable, Sendable {
    public enum Style: String, Codable, Sendable { case primary, link }

    public var id: String
    public var label: String
    public var style: Style
}

public struct FirstRunState: Codable, Equatable, Sendable {
    public var ready: Bool
    public var openSetup: Bool
}

public struct AvailableProvider: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var enabled: Bool
    public var canDisable: Bool
    public var helpText: String?
}

public struct ProviderState: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var enabled: Bool
    public var status: StatusState
    public var fetchedAt: Date
    public var ageText: String
    public var dataFromText: String?
    public var emptyText: String?
    public var placeholderLabels: [String]
    public var nextRefreshAt: Date
    public var nextRefreshText: String
    public var limits: [LimitState]
    public var headlineLimitId: String?
    public var sessionLimitId: String?
    public var weeklyLimitId: String?
    public var scopedLimitId: String?
    public var panel: PanelState
    public var lowFuel: Bool
    public var lowFuelText: String?
    public var alert: ProviderAlert?
    public var helpText: String
    public var resets: ResetsState?
}

/// Left out for a provider with no reset and no result to show, so older messages stay as they were.
public struct ResetsState: Codable, Equatable, Sendable {
    public var countText: String?
    public var countHelp: String?
    public var rowText: String?
    public var isNew: Bool
    public var canUse: Bool
    /// Present exactly when `canUse` is true; `useReset` has to repeat it.
    public var offer: String?
    public var working: Bool
    public var resultText: String?
    public var fallbackURL: String?
    public var fallbackText: String?
    public var useText: String
    public var checkingText: String
    public var confirmTitle: String
    public var confirmDetail: String
    public var cancelText: String
}

public struct StatusState: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case ok, stale, needsSignIn, accessDenied, error, rateLimited }
    public enum Tone: String, Codable, Sendable { case normal, warning, error }

    public var kind: Kind
    public var message: String?
    public var tone: Tone
    public var offersSignIn: Bool
    public var offersSetup: Bool
    public var until: Date?
}

public struct LimitState: Codable, Equatable, Sendable {
    public enum Palette: String, Codable, Sendable { case red, orange, green, white, purple }

    public var id: String
    public var label: String
    public var percentUsed: Double
    public var displayPercent: Int
    public var percentText: String
    public var shortPercentText: String
    public var barFraction: Double
    public var severity: Severity
    public var palette: Palette
    public var purpleLevel: Double?
    public var barLetter: String
    public var resetsAt: Date?
    public var resetText: String?
    public var resetHint: String?
    public var forecastText: String?
    public var lowFuel: Bool
    public var lowFuelHint: String?
    public var helpText: String
}

public struct PanelState: Codable, Equatable, Sendable {
    public var percentText: String
    public var backLimitId: String?
    public var frontLimitId: String?
    public var doubleBarLimitIds: [String]
    public var minimizedText: String
    public var minimizedLowFuel: Bool
    public var resetsText: String?
    public var resetsHelp: String?
    public var resetsNew: Bool?
}

public struct ProviderAlert: Codable, Equatable, Sendable {
    public enum Badge: String, Codable, Sendable { case warning, critical, lowFuel }

    public var startedAt: Date
    public var critical: Bool
    public var lowFuel: Bool
    public var badge: Badge
}

public struct TrayState: Codable, Equatable, Sendable {
    public var text: String
    public var providerId: String?
    public var severity: Severity
    public var lowFuel: Bool
    public var dot: Bool
    public var tooltip: String
}

public struct RefreshState: Codable, Equatable, Sendable {
    public var inFlight: Bool
    public var manualAllowed: Bool
    public var manualAllowedAt: Date?
    public var manualWaitText: String?
}

public struct AlertsState: Codable, Equatable, Sendable {
    public var active: Bool
    public var endsAt: Date?
    public var blinkPeriod: Double
    public var blinks: Int
}

public enum OutboundMessage: Equatable, Sendable {
    case hello(HelloMessage)
    case state(StateMessage)
    case notify(NotifyMessage)
    case diagnostics(DiagnosticsMessage)

    public var type: String {
        switch self {
        case .hello: return "hello"
        case .state: return "state"
        case .notify: return "notify"
        case .diagnostics: return "diagnostics"
        }
    }
}

public enum SetupAction: String, Sendable {
    case setUp, tryAgain, dontUse, use, cancel
}

public enum InboundMessage: Equatable, Sendable {
    case refresh
    case setSetting(key: String, value: JSONValue)
    case setProviderEnabled(provider: ProviderID, enabled: Bool)
    case copyDiagnostics
    case menuOpened
    case networkChanged(connected: Bool)
    case quit
    /// A nil provider is allowed only for `cancel`, which then stops every row.
    case setup(provider: ProviderID?, action: SetupAction)
    case setupInspect
    case signIn(provider: ProviderID)
    case whatsNewSeen
    case update(UpdateAction)
    case useReset(provider: ProviderID, confirmed: Bool, offer: String?)
    case resetsSeen(provider: ProviderID)
}

public enum MessageCodec {
    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                                          : [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func data(_ message: OutboundMessage, pretty: Bool = false) throws -> Data {
        let encoder = encoder(pretty: pretty)
        switch message {
        case .hello(let value): return try encoder.encode(value)
        case .state(let value): return try encoder.encode(value)
        case .notify(let value): return try encoder.encode(value)
        case .diagnostics(let value): return try encoder.encode(value)
        }
    }

    /// One protocol line, without the trailing newline.
    public static func line(_ message: OutboundMessage) throws -> String {
        String(decoding: try data(message), as: UTF8.self)
    }

    public static func decodeOutbound(_ data: Data) throws -> OutboundMessage {
        let decoder = decoder()
        let type = try decoder.decode(Envelope.self, from: data).type
        switch type {
        case "hello": return .hello(try decoder.decode(HelloMessage.self, from: data))
        case "state": return .state(try decoder.decode(StateMessage.self, from: data))
        case "notify": return .notify(try decoder.decode(NotifyMessage.self, from: data))
        case "diagnostics": return .diagnostics(try decoder.decode(DiagnosticsMessage.self, from: data))
        default: throw CodecError.unknownType
        }
    }

    public enum CodecError: Error, Equatable { case notAnObject, unknownType, badField }

    /// Nil for anything the engine does not understand; the caller logs and ignores it.
    public static func decodeInbound(_ line: String) -> InboundMessage? {
        guard let data = line.data(using: .utf8),
              case .object(let object)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              let type = object["type"]?.stringValue else { return nil }
        switch type {
        case "refresh": return .refresh
        case "copyDiagnostics": return .copyDiagnostics
        case "menuOpened": return .menuOpened
        case "quit": return .quit
        case "setupInspect": return .setupInspect
        case "whatsNewSeen": return .whatsNewSeen
        case "setup":
            guard let action = object["action"]?.stringValue.flatMap(SetupAction.init(rawValue:)) else { return nil }
            guard let raw = object["provider"]?.stringValue else { return action == .cancel ? .setup(provider: nil, action: action) : nil }
            guard let provider = offeredProvider(raw) else { return nil }
            return .setup(provider: provider, action: action)
        case "signIn":
            guard let provider = offeredProvider(object["provider"]?.stringValue) else { return nil }
            return .signIn(provider: provider)
        case "update":
            guard let action = object["action"]?.stringValue.flatMap(UpdateAction.init(rawValue:)) else { return nil }
            return .update(action)
        case "useReset":
            guard let raw = object["provider"]?.stringValue, let provider = ProviderID(rawValue: raw) else { return nil }
            return .useReset(provider: provider, confirmed: object["confirmed"] == .bool(true),
                             offer: object["offer"]?.stringValue)
        case "resetsSeen":
            guard let raw = object["provider"]?.stringValue, let provider = ProviderID(rawValue: raw) else { return nil }
            return .resetsSeen(provider: provider)
        case "setSetting":
            guard let key = object["key"]?.stringValue, let value = object["value"] else { return nil }
            return .setSetting(key: key, value: value)
        case "setProviderEnabled":
            guard let provider = offeredProvider(object["provider"]?.stringValue),
                  let enabled = object["enabled"]?.boolValue else { return nil }
            return .setProviderEnabled(provider: provider, enabled: enabled)
        case "networkChanged":
            guard let connected = object["connected"]?.boolValue else { return nil }
            return .networkChanged(connected: connected)
        default:
            return nil
        }
    }

    private static func offeredProvider(_ raw: String?) -> ProviderID? {
        raw.flatMap(ProviderID.init(rawValue:)).flatMap { EnginePlatform.current.providers.contains($0) ? $0 : nil }
    }

    public static func encodeInbound(_ message: InboundMessage) -> String {
        var object: [String: JSONValue]
        switch message {
        case .refresh: object = ["type": .string("refresh")]
        case .copyDiagnostics: object = ["type": .string("copyDiagnostics")]
        case .menuOpened: object = ["type": .string("menuOpened")]
        case .quit: object = ["type": .string("quit")]
        case .setSetting(let key, let value):
            object = ["type": .string("setSetting"), "key": .string(key), "value": value]
        case .setProviderEnabled(let provider, let enabled):
            object = ["type": .string("setProviderEnabled"), "provider": .string(provider.rawValue), "enabled": .bool(enabled)]
        case .networkChanged(let connected):
            object = ["type": .string("networkChanged"), "connected": .bool(connected)]
        case .setup(let provider, let action):
            object = ["type": .string("setup"), "action": .string(action.rawValue)]
            if let provider { object["provider"] = .string(provider.rawValue) }
        case .setupInspect: object = ["type": .string("setupInspect")]
        case .whatsNewSeen: object = ["type": .string("whatsNewSeen")]
        case .update(let action): object = ["type": .string("update"), "action": .string(action.rawValue)]
        case .signIn(let provider):
            object = ["type": .string("signIn"), "provider": .string(provider.rawValue)]
        case .useReset(let provider, let confirmed, let offer):
            object = ["type": .string("useReset"), "provider": .string(provider.rawValue), "confirmed": .bool(confirmed)]
            if let offer { object["offer"] = .string(offer) }
        case .resetsSeen(let provider):
            object = ["type": .string("resetsSeen"), "provider": .string(provider.rawValue)]
        }
        let data = (try? encoder().encode(JSONValue.object(object))) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private struct Envelope: Decodable { let type: String }
}
