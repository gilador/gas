import SwiftUI

@MainActor
final class WhatsNewModel: ObservableObject {
    static let shared = WhatsNewModel()

    @Published private(set) var hasUnseen = false

    func markUnseen() {
        hasUnseen = true
    }

    func markSeen() {
        UserDefaults.standard.set(WhatsNew.revision, forKey: WhatsNew.seenKey)
        hasUnseen = false
    }
}
