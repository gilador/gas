import Foundation

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, display, providers, notifications, floatingPanel, privacy, about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: return "General"
        case .display: return "Display"
        case .providers: return "Providers"
        case .notifications: return "Notifications"
        case .floatingPanel: return "Floating panel"
        case .privacy: return "Privacy"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .display: return "textformat.size"
        case .providers: return "square.stack.3d.up"
        case .notifications: return "bell"
        case .floatingPanel: return "macwindow.on.rectangle"
        case .privacy: return "hand.raised"
        case .about: return "info.circle"
        }
    }
}
