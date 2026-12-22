import Foundation
import UsageCore

struct WhatsNewItem {
    let symbol: String
    let title: String
    let detail: String
}

enum WhatsNew {
    static let revision = 6
    static let seenKey = "whatsNewSeenRevision"

    @MainActor
    static var items: [WhatsNewItem] { seasonal(HolidayClock.shared.theme) + releaseItems }

    static let releaseItems = [
        WhatsNewItem(symbol: "arrow.triangle.2.circlepath", title: "Limit resets",
                     detail: "gas shows the resets you have, tells you when you get one, and can use one for you."),
        WhatsNewItem(symbol: "wrench.and.screwdriver", title: "Bug fixes",
                     detail: "Copy diagnostics in Settings now shows why setting up a tool failed."),
        WhatsNewItem(symbol: "pc", title: "Now on Windows",
                     detail: "gas now runs on Windows too. Get it from GitHub."),
        WhatsNewItem(symbol: "rectangle.compress.vertical", title: "Minimized panel",
                     detail: "Click the pill at the top of the floating panel to hide the bars."),
        WhatsNewItem(symbol: "sidebar.left", title: "Settings sidebar",
                     detail: "Jump to any section from the list on the left."),
    ]

    static func seasonal(_ theme: SeasonalTheme?) -> [WhatsNewItem] {
        let detail = "A festive hat sits on the floating panel. Turn it off in Settings → Floating panel."
        switch theme {
        case .christmas: return [WhatsNewItem(symbol: "gift", title: "Merry Christmas 🎄", detail: detail)]
        case .newYear: return [WhatsNewItem(symbol: "party.popper", title: "Happy New Year 🎉", detail: detail)]
        case nil: return []
        }
    }
}
