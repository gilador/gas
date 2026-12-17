import Foundation

struct WhatsNewItem {
    let symbol: String
    let title: String
    let detail: String
}

enum WhatsNew {
    static let revision = 4
    static let seenKey = "whatsNewSeenRevision"

    static let items = [
        WhatsNewItem(symbol: "sparkles", title: "Gemini & Antigravity support",
                     detail: "Track Gemini usage via Antigravity (agy) or Gemini CLI. Turn it on in Settings → Providers."),
        WhatsNewItem(symbol: "rectangle.on.rectangle", title: "Floating panel options",
                     detail: "Opt in to show signed-in usernames and choose whether the panel appears on all screens or the main screen only."),
    ]
}
