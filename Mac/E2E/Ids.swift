enum Ids {
    static let menuBar = "gas.menubar"
    static let popup = "popup"
    static let popupUpdated = "popup.updated"
    static let popupRefresh = "popup.refresh"
    static let popupSettings = "popup.settings"
    static let popupSetup = "popup.setup"
    static let popupQuit = "popup.quit"
    static let popupWhatsNew = "popup.whatsnew"
    static let popupUpdate = "popup.update"
    static let popupDevBuild = "popup.devbuild"
    static let panel = "panel"
    static let panelHoliday = "panel.holiday"
    static let settings = "settings"
    static let settingsSetup = "settings.setup"
    static let renewOpenAIToken = "settings.renewOpenAIToken"
    static let usageDisplay = "settings.usageDisplay"
    static let showResetCountdown = "settings.showResetCountdown"
    static let panelMinimized = "settings.panelMinimized"
    static let panelExtended = "settings.panelExtended"
    static let panelHorizontal = "settings.panelHorizontal"
    static let holidayDecoration = "settings.holidayDecoration"
    static let menuBarFontSize = "settings.menuBarFontSize"
    static let dialog = "dialog"
    static let dialogPrimary = "dialog.primary"
    static let dialogSecondary = "dialog.secondary"
    static let whatsNew = "whatsnew"
    static let whatsNewEarlier = "whatsnew.earlier"
    static let whatsNewDone = "whatsnew.done"
    static let setup = "setup"
    static let setupRows = "setup.row."
    static let privacy = "privacy"
    static let privacyClose = "privacy.close"

    static func popupProvider(_ provider: String) -> String { "popup.provider.\(provider)" }
    static func limitValue(_ provider: String, _ limit: String) -> String { "\(popupProvider(provider)).limit.\(limit).value" }
    static func limitReset(_ provider: String, _ limit: String) -> String { "\(popupProvider(provider)).limit.\(limit).reset" }
    static func resets(_ provider: String) -> String { "\(popupProvider(provider)).resets" }
    static func useReset(_ provider: String) -> String { "\(popupProvider(provider)).useReset" }
    static func settingsProvider(_ provider: String) -> String { "settings.provider.\(provider)" }
    static func settingsSidebar(_ section: String) -> String { "settings.sidebar.\(section)" }
    /// The section that holds a control.
    static func settingsSection(of control: String) -> String {
        switch control {
        case panelMinimized, panelExtended, panelHorizontal, holidayDecoration: return "floatingPanel"
        case usageDisplay, showResetCountdown, menuBarFontSize: return "display"
        default: return "providers"
        }
    }

    static func settingsSection(_ section: String) -> String { "settings.section.\(section)" }
    static func whatsNewItem(_ index: Int) -> String { "whatsnew.item.\(index)" }
    static func panelProvider(_ provider: String) -> String { "panel.provider.\(provider)" }
    static func setupRow(_ provider: String) -> String { setupRows + provider }
}
