import Foundation

public struct AnalyticsDetails: Equatable, Sendable {
    public var providersEnabled: [ProviderID]
    public var providersSignedOut: [ProviderID]
    public var errorCategories: [ProviderID: [String: Int]]
    public var menuOpens: Int
    public var lowFuelWarnings: Int
    public var resetNotifications: Int
    public var resetsUsed: Int
    public var feedbackBugClicks: Int
    public var feedbackFeatureClicks: Int
    public var starClicks: Int
    public var floatingPanel: Bool
    public var forecast: Bool
    public var resetCountdown: Bool
    public var doubleBars: Bool
    public var horizontalPanel: Bool
    public var launchAtLogin: Bool
    public var autoUpdate: Bool
    public var renewClaudeToken: Bool
    public var notifications: Bool
    public var displayMode: String
    public var language: String

    public init(
        providersEnabled: [ProviderID],
        providersSignedOut: [ProviderID],
        errorCategories: [ProviderID: [String: Int]],
        menuOpens: Int,
        lowFuelWarnings: Int,
        resetNotifications: Int,
        resetsUsed: Int,
        feedbackBugClicks: Int,
        feedbackFeatureClicks: Int,
        starClicks: Int,
        floatingPanel: Bool,
        forecast: Bool,
        resetCountdown: Bool,
        doubleBars: Bool,
        horizontalPanel: Bool,
        launchAtLogin: Bool,
        autoUpdate: Bool,
        renewClaudeToken: Bool,
        notifications: Bool,
        displayMode: String,
        language: String
    ) {
        self.providersEnabled = providersEnabled
        self.providersSignedOut = providersSignedOut
        self.errorCategories = errorCategories
        self.menuOpens = menuOpens
        self.lowFuelWarnings = lowFuelWarnings
        self.resetNotifications = resetNotifications
        self.resetsUsed = resetsUsed
        self.feedbackBugClicks = feedbackBugClicks
        self.feedbackFeatureClicks = feedbackFeatureClicks
        self.starClicks = starClicks
        self.floatingPanel = floatingPanel
        self.forecast = forecast
        self.resetCountdown = resetCountdown
        self.doubleBars = doubleBars
        self.horizontalPanel = horizontalPanel
        self.launchAtLogin = launchAtLogin
        self.autoUpdate = autoUpdate
        self.renewClaudeToken = renewClaudeToken
        self.notifications = notifications
        self.displayMode = displayMode
        self.language = language
    }
}

public enum AnalyticsPayload {
    public static func osString(_ v: OperatingSystemVersion) -> String {
        "\(v.majorVersion).\(v.minorVersion)"
    }

    public static func batch(
        apiKey: String,
        installID: String,
        appVersion: String,
        osVersion: OperatingSystemVersion,
        details: AnalyticsDetails?,
        now: Date
    ) throws -> Data {
        let timestamp = ISO8601DateFormatter().string(from: now)
        func item(_ event: String, _ extra: [String: Any]) -> [String: Any] {
            var properties = extra
            properties["app"] = "gas"
            properties["$process_person_profile"] = false
            properties["$geoip_disable"] = true
            return [
                "event": event,
                "distinct_id": installID,
                "timestamp": timestamp,
                "properties": properties
            ]
        }

        var events = [
            item("gas_active", [
                "app_version": appVersion,
                "os_version": osString(osVersion)
            ])
        ]
        if let d = details {
            var errors: [String: [String: Int]] = [:]
            for (provider, counts) in d.errorCategories { errors[provider.rawValue] = counts }
            events.append(item("gas_details", [
                "providers_enabled": d.providersEnabled.map(\.rawValue),
                "providers_signed_out": d.providersSignedOut.map(\.rawValue),
                "provider_error_categories": errors,
                "menu_opens": d.menuOpens,
                "low_fuel_warnings": d.lowFuelWarnings,
                "reset_notifications": d.resetNotifications,
                "resets_used": d.resetsUsed,
                "feedback_bug_clicks": d.feedbackBugClicks,
                "feedback_feature_clicks": d.feedbackFeatureClicks,
                "star_clicks": d.starClicks,
                "floating_panel": d.floatingPanel,
                "forecast": d.forecast,
                "reset_countdown": d.resetCountdown,
                "double_bars": d.doubleBars,
                "horizontal_panel": d.horizontalPanel,
                "launch_at_login": d.launchAtLogin,
                "auto_update": d.autoUpdate,
                "renew_claude_token": d.renewClaudeToken,
                "notifications": d.notifications,
                "display_mode": d.displayMode,
                "language": d.language
            ]))
        }
        return try JSONSerialization.data(
            withJSONObject: ["api_key": apiKey, "batch": events],
            options: [.sortedKeys]
        )
    }
}
