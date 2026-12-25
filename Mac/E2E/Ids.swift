enum Ids {
    static let menuBar = "gas.menubar"
    static let popup = "popup"
    static let popupUpdated = "popup.updated"
    static let popupRefresh = "popup.refresh"
    static let popupSettings = "popup.settings"
    static let popupSetup = "popup.setup"
    static let popupQuit = "popup.quit"
    static let panel = "panel"
    static let settings = "settings"
    static let settingsSetup = "settings.setup"
    static let setup = "setup"
    static let setupRows = "setup.row."
    static let privacy = "privacy"
    static let privacyClose = "privacy.close"

    static func popupProvider(_ provider: String) -> String { "popup.provider.\(provider)" }
    static func limitValue(_ provider: String, _ limit: String) -> String { "\(popupProvider(provider)).limit.\(limit).value" }
    static func limitReset(_ provider: String, _ limit: String) -> String { "\(popupProvider(provider)).limit.\(limit).reset" }
    static func panelProvider(_ provider: String) -> String { "panel.provider.\(provider)" }
    static func setupRow(_ provider: String) -> String { setupRows + provider }
}
