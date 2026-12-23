import AppKit

enum PanelSpaceScope: String, CaseIterable {
    case allScreens
    case mainScreenOnly

    static let key = "panelSpaceScope"

    static func current(_ raw: String? = UserDefaults.standard.string(forKey: key)) -> PanelSpaceScope {
        raw.flatMap(PanelSpaceScope.init(rawValue:)) ?? .allScreens
    }

    var title: String {
        switch self {
        case .allScreens: return "All screens & full-screen"
        case .mainScreenOnly: return "Main screen only"
        }
    }

    var collectionBehavior: NSWindow.CollectionBehavior {
        switch self {
        case .allScreens:
            return [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        case .mainScreenOnly:
            // Keep .canJoinAllSpaces so switching desktops on the main display keeps the panel visible.
            return [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
    }
}
