import Foundation
import UsageCore

public struct WhatsNewItem: Codable, Equatable, Sendable {
    public var icon: String
    public var title: String
    public var detail: String
}

public struct WhatsNewRelease: Codable, Equatable, Sendable {
    public var version: String
    public var items: [WhatsNewItem]
}

public struct WhatsNewState: Codable, Equatable, Sendable {
    public var unseen: Bool
    public var title: String
    public var revision: Int
    public var items: [WhatsNewItem]
    public var history: [WhatsNewRelease]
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
    public static let revision = 9
    public static let seenKey = "whatsNewSeenRevision"
    public static let title = "What's new in gas"

    public static let notes = ReleaseNotes<WhatsNewItem>(
        latest: [
            WhatsNewItem(icon: "update", title: "Update checks on busy networks", detail: "Many people on one network? gas can still check for updates when GitHub's hourly limit is used up."),
            WhatsNewItem(icon: "panel", title: "The panel lands where you drop it", detail: "After a quick drag, the floating panel no longer stops a few pixels short of the pointer."),
            WhatsNewItem(icon: "resets", title: "Who gives resets", detail: "Settings → Notifications lists the providers that can tell you about a new reset. Today that is OpenAI.")
        ],
        history: [
            .init(version: "1.0.46", items: [
                WhatsNewItem(icon: "fixes", title: "Codex is found right away", detail: "gas finds Codex right after gas is installed or updated, and Set up no longer stops with an install error."),
                WhatsNewItem(icon: "login", title: "Sign in again from gas", detail: "Switched accounts? When gas can't renew a sign-in, a Sign in button opens the page you need, and your usage updates right after."),
                WhatsNewItem(icon: "login", title: "OpenAI token renewal", detail: "When the OpenAI token expires, gas lets Codex renew it. Turn it off in Settings → Providers."),
                WhatsNewItem(icon: "update", title: "Clearer update check", detail: "When GitHub is busy, gas tells you when to try again.")
            ]),
            .init(version: "1.0.45", items: [
                WhatsNewItem(icon: "gemini", title: "Gemini & Antigravity support",
                             detail: "Track Gemini usage via Antigravity (agy) or Gemini CLI. gas shows it when you have either one."),
                WhatsNewItem(icon: "fixes", title: "Only the tools you have", detail: "gas shows the tools you have installed, and Set up now lists Claude, OpenAI, xAI and Gemini."),
                WhatsNewItem(icon: "update", title: "Refresh updates everything", detail: "A click, or the 5-minute timer, now refreshes Claude, OpenAI, xAI and Gemini together.")
            ]),
            .init(version: "1.0.43", items: [
                WhatsNewItem(icon: "resets", title: "Never miss a reset", detail: "See your limit resets on the panel, hear when a new one lands, and click the count to use one."),
                WhatsNewItem(icon: "heart", title: "Show gas some love", detail: "The heart at the bottom of the menu opens About.")
            ]),
            .init(version: "1.0.42", items: [
                WhatsNewItem(icon: "fixes", title: "Bug fixes", detail: "Copy diagnostics in Settings now shows why setting up a tool failed.")
            ]),
            .init(version: "1.0.40", items: [
                WhatsNewItem(icon: "sidebar", title: "Settings sidebar", detail: "Jump to any section from the list on the left."),
                WhatsNewItem(icon: "panel", title: "Minimized panel", detail: "Click the pill at the top of the floating panel to hide the bars."),
                WhatsNewItem(icon: "login", title: "Launch at login", detail: "gas now starts with Windows. Turn it off in Settings → General."),
                WhatsNewItem(icon: "update", title: "Updates", detail: "gas tells you when a new version is out and installs it for you.")
            ])
        ])

    /// The greeting follows the date only, not the decoration switch, as on the Mac.
    public static func items(_ season: SeasonalTheme?) -> [WhatsNewItem] {
        let detail = "A festive hat sits on the floating panel. Turn it off in Settings → Floating panel."
        switch season {
        case .christmas: return [WhatsNewItem(icon: "holiday-christmas", title: "Merry Christmas 🎄", detail: detail)] + notes.latest
        case .newYear: return [WhatsNewItem(icon: "holiday-newyear", title: "Happy New Year 🎉", detail: detail)] + notes.latest
        case nil: return notes.latest
        }
    }

    public static func state(settings: SettingsStore, input: WhatsNewInput, season: SeasonalTheme?) -> WhatsNewState {
        let unseen = input.forcedUnseen || WhatsNewDecision.shouldShow(lastSeen: settings.whatsNewSeenRevision, latest: revision,
                                                                       freshInstall: input.freshInstall)
        return WhatsNewState(unseen: unseen, title: title, revision: revision, items: items(season),
                             history: notes.history.map { WhatsNewRelease(version: $0.version, items: $0.items) })
    }

    public static func forcedUnseen(environment: [String: String], isDebug: Bool = ServiceEndpoints.isDebugBuild) -> Bool {
        isDebug && !(environment["GAS_DEBUG_WHATSNEW"] ?? "").isEmpty
    }
}
