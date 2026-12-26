import SwiftUI
import AppKit
import UsageCore

struct WhatsNewView: View {
    var embedded = false
    var onSize: ((CGSize) -> Void)? = nil
    let onDone: () -> Void
    @State private var showsEarlier = false

    var body: some View {
        Group {
            if let onSize {
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGSize.self, of: { $0.size }, action: onSize)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            } else {
                content
            }
        }
        .onAppear { showsEarlier = false }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: embedded ? 12 : 16) {
            Text("What's new in gas")
                .font(embedded ? .headline : .title2.bold())
            ForEach(Array(WhatsNew.items.enumerated()), id: \.element.title) { index, item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.symbol)
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.headline)
                            .accessibilityIdentifier("whatsnew.item.\(index)")
                        Text(item.detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !WhatsNew.notes.history.isEmpty {
                earlier
            }
            HStack {
                Button("★ Star on GitHub") {
                    NSWorkspace.shared.open(FeedbackLinks.repo)
                    AnalyticsService.shared.recordFeedback(.star)
                }
                Spacer()
                Button("Got it", action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("whatsnew.done")
            }
        }
        .padding(embedded ? 0 : 22)
        .frame(width: embedded ? nil : 320, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("whatsnew")
    }

    private var earlier: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { showsEarlier.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(showsEarlier ? 90 : 0))
                        .animation(.easeInOut(duration: 0.15), value: showsEarlier)
                    Text("Earlier")
                    Spacer()
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("whatsnew.earlier")
            if showsEarlier {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(WhatsNew.notes.history, id: \.version) { release in
                            Text(release.version)
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            ForEach(Array(release.items.enumerated()), id: \.element.title) { index, item in
                                row(item, index: firstIndex(of: release.version) + index)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func firstIndex(of version: String) -> Int {
        WhatsNew.items.count + WhatsNew.notes.history.prefix { $0.version != version }.reduce(0) { $0 + $1.items.count }
    }

    private func row(_ item: WhatsNewItem, index: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.symbol)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("whatsnew.item.\(index)")
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
