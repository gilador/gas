import SwiftUI

struct ShinyText: View {
    let text: String
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false

    var body: some View {
        let label = Text(text).foregroundStyle(color)
        if reduceMotion {
            label
        } else {
            label
                .overlay {
                    GeometryReader { proxy in
                        let width = proxy.size.width
                        LinearGradient(colors: [.clear, .white.opacity(0.6), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: width * 0.6)
                            .offset(x: sweep ? width : -width * 0.6)
                    }
                    .mask(Text(text))
                }
                .onAppear {
                    withAnimation(.linear(duration: 2).repeatForever(autoreverses: false)) { sweep = true }
                }
        }
    }
}
