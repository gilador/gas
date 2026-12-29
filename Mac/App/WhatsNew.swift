import Foundation
import UsageCore

struct WhatsNewItem {
    let symbol: String
    let title: String
    let detail: String
}

enum WhatsNew {
    static let revision = 9
    static let seenKey = "whatsNewSeenRevision"

    @MainActor
    static var items: [WhatsNewItem] { seasonal(HolidayClock.shared.theme) + notes.latest }

    static let notes = ReleaseNotes<WhatsNewItem>(
        latest: [
            WhatsNewItem(symbol: "arrow.down.circle", title: "Update checks on busy networks",
                         detail: "Many people on one network? gas can still check for updates when GitHub's hourly limit is used up."),
            WhatsNewItem(symbol: "arrow.triangle.2.circlepath", title: "Who gives resets",
                         detail: "Settings → Notifications lists the providers that can tell you about a new reset. Today that is OpenAI."),
        ],
        history: [
            .init(version: "1.0.46", items: [
                WhatsNewItem(symbol: "person.crop.circle.badge.checkmark", title: "Sign in again from gas",
                             detail: "Switched accounts? When gas can't renew a sign-in, a Sign in button opens the page you need, and your usage updates right after."),
                WhatsNewItem(symbol: "key", title: "OpenAI token renewal",
                             detail: "When the OpenAI token expires, gas lets Codex renew it. Turn it off in Settings → Providers."),
                WhatsNewItem(symbol: "arrow.down.circle", title: "Clearer update check",
                             detail: "When GitHub is busy, gas tells you when to try again."),
            ]),
            .init(version: "1.0.45", items: [
                WhatsNewItem(symbol: "sparkles", title: "Gemini & Antigravity support",
                             detail: "Track Gemini usage via Antigravity (agy) or Gemini CLI. gas shows it when you have either one."),
                WhatsNewItem(symbol: "rectangle.on.rectangle", title: "Floating panel options",
                             detail: "Opt in to show signed-in usernames and choose whether the panel appears on all screens or the main screen only."),
                WhatsNewItem(symbol: "checklist", title: "Only the tools you have",
                             detail: "gas shows the tools you have installed, and Set up now lists Claude, OpenAI, xAI and Gemini."),
                WhatsNewItem(symbol: "arrow.clockwise", title: "Refresh updates everything",
                             detail: "A click, or the 5-minute timer, now refreshes Claude, OpenAI, xAI and Gemini together."),
                WhatsNewItem(symbol: "bolt", title: "Light at login",
                             detail: "gas stays light on CPU and memory when it starts at login."),
            ]),
            .init(version: "1.0.43", items: [
                WhatsNewItem(symbol: "arrow.triangle.2.circlepath", title: "Never miss a reset",
                             detail: "See your limit resets on the panel, hear when a new one lands, and click the count to use one."),
                WhatsNewItem(symbol: "heart", title: "Show gas some love",
                             detail: "The heart at the bottom of the menu opens About."),
            ]),
            .init(version: "1.0.42", items: [
                WhatsNewItem(symbol: "wrench.and.screwdriver", title: "Bug fixes",
                             detail: "Copy diagnostics in Settings now shows why setting up a tool failed."),
            ]),
            .init(version: "1.0.39", items: [
                WhatsNewItem(symbol: "pc", title: "Now on Windows",
                             detail: "gas now runs on Windows too. Get it from GitHub."),
                WhatsNewItem(symbol: "rectangle.compress.vertical", title: "Minimized panel",
                             detail: "Click the pill at the top of the floating panel to hide the bars."),
            ]),
            .init(version: "1.0.38", items: [
                WhatsNewItem(symbol: "sidebar.left", title: "Settings sidebar",
                             detail: "Jump to any section from the list on the left."),
            ]),
            .init(version: "1.0.37", items: [
                WhatsNewItem(symbol: "bubble.left.and.exclamationmark.bubble.right", title: "Feedback from Settings",
                             detail: "Report a problem or suggest a feature, straight to GitHub."),
                WhatsNewItem(symbol: "chart.bar", title: "Anonymous check-in",
                             detail: "Choose what gas shares in Settings → Privacy."),
            ]),
            .init(version: "1.0.35", items: [
                WhatsNewItem(symbol: "fuelpump", title: "Pace forecast",
                             detail: "See when a limit will run out at your current pace."),
                WhatsNewItem(symbol: "exclamationmark.triangle", title: "Low fuel warning",
                             detail: "A fuel pump appears when less than 30 minutes are left."),
                WhatsNewItem(symbol: "clock", title: "Time left until reset",
                             detail: "The reset line now counts down. Switch back to the date in Settings → Display."),
            ]),
        ])

    static func seasonal(_ theme: SeasonalTheme?) -> [WhatsNewItem] {
        let detail = "A festive hat sits on the floating panel. Turn it off in Settings → Floating panel."
        switch theme {
        case .christmas: return [WhatsNewItem(symbol: "gift", title: "Merry Christmas 🎄", detail: detail)]
        case .newYear: return [WhatsNewItem(symbol: "party.popper", title: "Happy New Year 🎉", detail: detail)]
        case nil: return []
        }
    }
}
