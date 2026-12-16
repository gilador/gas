import Foundation
import UsageCore

public struct WhatsNewItem: Codable, Equatable, Sendable {
    public var icon: String
    public var title: String
    public var detail: String
}

public struct WhatsNewState: Codable, Equatable, Sendable {
    public var unseen: Bool
    public var title: String
    public var revision: Int
    public var items: [WhatsNewItem]
}

/// What decides `whatsNew.unseen` besides the stored revision.
public struct WhatsNewInput: Equatable, Sendable {
    public var freshInstall: Bool
    public var forcedUnseen: Bool

    public init(freshInstall: Bool = false, forcedUnseen: Bool = false) {
        self.freshInstall = freshInstall
        self.forcedUnseen = forcedUnseen
    }
}

/// The Windows notes; the Mac app keeps its own list.
public enum WhatsNewNotes {
    public static let revision = 3
    public static let seenKey = "whatsNewSeenRevision"
    public static let title = "What's new in gas"

    public static let items = [
        WhatsNewItem(icon: "sidebar", title: "Settings sidebar", detail: "Jump to any section from the list on the left."),
        WhatsNewItem(icon: "panel", title: "Minimized panel", detail: "Click the pill at the top of the floating panel to hide the bars."),
        WhatsNewItem(icon: "login", title: "Launch at login", detail: "gas now starts with Windows. Turn it off in Settings → General.")
    ]

    public static func state(settings: SettingsStore, input: WhatsNewInput) -> WhatsNewState {
        let unseen = input.forcedUnseen || WhatsNewDecision.shouldShow(lastSeen: settings.whatsNewSeenRevision, latest: revision,
                                                                       freshInstall: input.freshInstall)
        return WhatsNewState(unseen: unseen, title: title, revision: revision, items: items)
    }

    public static func forcedUnseen(environment: [String: String], isDebug: Bool = ServiceEndpoints.isDebugBuild) -> Bool {
        isDebug && !(environment["GAS_DEBUG_WHATSNEW"] ?? "").isEmpty
    }
}
