import SwiftUI
import AppKit
import UsageCore

struct WhatsNewView: View {
    var embedded = false
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: embedded ? 12 : 16) {
            Text("What's new in gas")
                .font(embedded ? .headline : .title2.bold())
            ForEach(WhatsNew.items, id: \.title) { item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.symbol)
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.headline)
                        Text(item.detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                Button("★ Star on GitHub") {
                    NSWorkspace.shared.open(FeedbackLinks.repo)
                    AnalyticsService.shared.recordFeedback(.star)
                }
                Spacer()
                Button("Got it", action: onDone)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(embedded ? 0 : 22)
        .frame(width: embedded ? nil : 320, alignment: .topLeading)
    }
}
