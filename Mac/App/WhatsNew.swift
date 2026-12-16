import Foundation

struct WhatsNewItem {
    let symbol: String
    let title: String
    let detail: String
}

enum WhatsNew {
    static let revision = 3
    static let seenKey = "whatsNewSeenRevision"

    static let items = [
        WhatsNewItem(symbol: "sidebar.left", title: "Settings sidebar",
                     detail: "Jump to any section from the list on the left."),
    ]
}
