import Foundation

struct WhatsNewItem {
    let symbol: String
    let title: String
    let detail: String
}

enum WhatsNew {
    static let revision = 2
    static let seenKey = "whatsNewSeenRevision"

    static let items = [
        WhatsNewItem(symbol: "bubble.left.and.exclamationmark.bubble.right", title: "Feedback from Settings",
                     detail: "Report a problem or suggest a feature, straight to GitHub."),
        WhatsNewItem(symbol: "chart.bar", title: "Anonymous check-in",
                     detail: "Choose what gas shares in Settings → Privacy."),
    ]
}
