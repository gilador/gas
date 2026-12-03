import Foundation

struct WhatsNewItem {
    let symbol: String
    let title: String
    let detail: String
}

enum WhatsNew {
    static let revision = 1
    static let seenKey = "whatsNewSeenRevision"

    static let items = [
        WhatsNewItem(symbol: "fuelpump", title: "Pace forecast",
                     detail: "See when a limit will run out at your current pace."),
        WhatsNewItem(symbol: "exclamationmark.triangle", title: "Low fuel warning",
                     detail: "A fuel pump appears when less than 30 minutes are left."),
        WhatsNewItem(symbol: "clock", title: "Time left until reset",
                     detail: "The reset line now counts down. Switch back to the date in Settings → Display."),
    ]
}
