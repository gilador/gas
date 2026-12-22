import SwiftUI

/// The heart in the menu asks for About once; opening Settings any other way leaves it alone.
@MainActor
final class AboutRequest: ObservableObject {
    @Published private(set) var number = 0
    private var taken = 0

    func ask() { number += 1 }

    func take() -> Bool {
        defer { taken = number }
        return taken != number
    }
}

struct HeartBurst: View {
    static let duration: TimeInterval = 1

    let progress: Double

    private struct Heart {
        let angle: Double
        let distance: CGFloat
        let size: CGFloat
        let tint: Color
    }

    private static let rose = Color(red: 1, green: 0.45, blue: 0.66)
    private static let hearts: [Heart] = [
        Heart(angle: 90, distance: 84, size: 14, tint: .pink),
        Heart(angle: 62, distance: 70, size: 10, tint: .red),
        Heart(angle: 118, distance: 74, size: 12, tint: rose),
        Heart(angle: 38, distance: 82, size: 16, tint: rose),
        Heart(angle: 142, distance: 86, size: 9, tint: .red),
        Heart(angle: 76, distance: 52, size: 8, tint: rose),
        Heart(angle: 103, distance: 48, size: 16, tint: .red),
        Heart(angle: 14, distance: 72, size: 11, tint: .pink),
        Heart(angle: 166, distance: 70, size: 13, tint: .pink),
        Heart(angle: 50, distance: 42, size: 12, tint: .pink),
        Heart(angle: 130, distance: 46, size: 8, tint: .pink),
        Heart(angle: -18, distance: 56, size: 9, tint: .red),
        Heart(angle: 198, distance: 54, size: 10, tint: rose),
        Heart(angle: 84, distance: 66, size: 11, tint: .red),
    ]

    var body: some View {
        let time = min(max(progress, 0), 1)
        let travel = 1 - pow(1 - time, 3)
        ZStack {
            if time < 1 {
                ForEach(Self.hearts.indices, id: \.self) { index in
                    let heart = Self.hearts[index]
                    let radians = heart.angle * .pi / 180
                    Image(systemName: "heart.fill")
                        .font(.system(size: heart.size))
                        .foregroundStyle(heart.tint)
                        .scaleEffect(0.4 + 0.6 * travel)
                        .offset(x: cos(radians) * heart.distance * travel,
                                y: -sin(radians) * heart.distance * travel)
                        .opacity(1 - time * time)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
