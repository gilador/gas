import SwiftUI
import UsageCore

struct DesktopPanelView: View {
    static let horizontalKey = "panelHorizontal"
    static let extendedKey = "panelExtended"
    static let minimizedKey = "panelMinimized"
    nonisolated static let showAccountKey = "panelShowAccount"
    /// The band along the top edge (right edge when horizontal) that holds the handle and flips the layout.
    private static let edgeThickness: CGFloat = 12
    private static let pillLength: CGFloat = 24
    private static let rowHeight: CGFloat = 26

    @ObservedObject var viewModel: UsageViewModel
    @ObservedObject var alerts: AlertCenter
    @ObservedObject var resets: ResetActions
    @ObservedObject var pointer: PointerTracker
    @ObservedObject private var updates = UpdateModel.shared
    @ObservedObject private var whatsNew = WhatsNewModel.shared
    @AppStorage("panelTransparency") private var panelTransparency = 0.05
    @AppStorage(horizontalKey) private var horizontal = false
    @AppStorage(extendedKey) private var extended = false
    @AppStorage(minimizedKey) private var minimized = false
    @AppStorage(ProviderSettings.key(.claude)) private var claudeEnabled = true
    @AppStorage(ProviderSettings.key(.openai)) private var openaiEnabled = true
    @AppStorage(ProviderSettings.key(.xai)) private var xaiEnabled = ProviderID.xai.isEnabledByDefault
    @AppStorage(ProviderSettings.key(.gemini)) private var geminiEnabled = ProviderID.gemini.isEnabledByDefault
    @State private var edgeFrame: CGRect = .zero
    @State private var pillFrame: CGRect = .zero
    let onTap: () -> Void
    let onDragStart: (CGSize) -> Void
    let onDragMove: () -> Void
    let onSize: (CGSize) -> Void
    @State private var dragging = false

    var body: some View {
        let _ = (claudeEnabled, openaiEnabled, xaiEnabled, geminiEnabled)
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
        layout { content }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .padding(horizontal ? EdgeInsets(top: 7, leading: 6, bottom: 7, trailing: 16)
                                : EdgeInsets(top: 10, leading: 4, bottom: 10, trailing: 4))
            .frame(width: horizontal ? nil : verticalWidth, alignment: .topLeading)
            .modifier(PanelGlass(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
            // A few points of slack keep a still click a tap that opens the menu.
            .gesture(drag(minimumDistance: 3))
            .overlay(alignment: .topLeading) {
                if updates.showsDot || whatsNew.hasUnseen {
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6).padding(5)
                }
            }
            .overlay { edgeHighlight }
            .overlay(alignment: horizontal ? .trailing : .top) { edge }
            .onPreferenceChange(EdgeFrameKey.self) { edgeFrame = $0 }
            .onPreferenceChange(PillFrameKey.self) { pillFrame = $0 }
            .opacity(1 - 0.9 * panelTransparency)
            .environment(\.colorScheme, .dark)
            .fixedSize()
            .onGeometryChange(for: CGSize.self, of: { $0.size }, action: onSize)
            // The corner the window keeps, and no minimum size, or AppKit grows the window itself from the other corner.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topTrailing)
    }

    /// The data can get too old for a reset while the panel stands still, so the click looks again.
    private func useReset(_ snapshot: UsageSnapshot) {
        if resets.state(for: snapshot).button == .ready {
            resets.use(snapshot.provider)
        } else {
            onTap()
        }
    }

    private var mode: PanelMode { PanelMode(minimized: minimized, doubleBars: extended) }

    private var verticalWidth: CGFloat {
        guard mode.extended else { return 44 }
        let hasTwoBars = viewModel.visibleSnapshots.contains {
            $0.sessionLimit != nil && $0.weeklyLimit != nil
        }
        return hasTwoBars ? 80 : 44
    }

    private var controlsVisible: Bool { pointer.location != nil }

    private var edge: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { horizontal.toggle() }
                .gesture(drag(minimumDistance: 3))
                .help(horizontal ? "Click for vertical layout" : "Click for horizontal layout")
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: EdgeFrameKey.self, value: proxy.frame(in: .global))
                })
            DragHandle(horizontal: horizontal, visible: controlsVisible, lit: pillHovered)
                // On the inner side of the band, clear of the edge that lights up.
                .frame(width: horizontal ? Self.edgeThickness : Self.pillLength,
                       height: horizontal ? Self.pillLength : Self.edgeThickness,
                       alignment: horizontal ? .leading : .bottom)
                .contentShape(Rectangle())
                .onTapGesture { minimized.toggle() }
                .gesture(drag(minimumDistance: 3))
                .help(mode.pillHelp)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: PillFrameKey.self, value: proxy.frame(in: .global))
                })
        }
        .frame(maxWidth: horizontal ? Self.edgeThickness : .infinity,
               maxHeight: horizontal ? .infinity : Self.edgeThickness)
    }

    /// Lights the glass border along the edge band while the pointer is on it.
    private var edgeHighlight: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(.white, lineWidth: 3)
            .mask(alignment: horizontal ? .trailing : .top) {
                Rectangle().frame(width: horizontal ? Self.edgeThickness : nil, height: horizontal ? nil : Self.edgeThickness)
            }
            .opacity(edgeHovered ? 0.8 : 0)
            .animation(.easeOut(duration: 0.15), value: edgeHovered)
            .allowsHitTesting(false)
    }

    private func drag(minimumDistance: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .onChanged { value in
                if !dragging {
                    dragging = true
                    onDragStart(value.translation)
                }
                onDragMove()
            }
            .onEnded { _ in dragging = false }
    }

    /// SwiftUI hover is silent in this never-active app, so the tracked pointer decides.
    private var edgeHovered: Bool {
        guard let pointer = pointer.location, edgeFrame != .zero else { return false }
        return edgeFrame.contains(pointer) && !pillFrame.contains(pointer)
    }

    private var pillHovered: Bool {
        guard let pointer = pointer.location, pillFrame != .zero else { return false }
        return pillFrame.contains(pointer)
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.board.isEmpty {
            Text("…").font(.caption).foregroundStyle(.secondary)
        } else {
            ForEach(Array(viewModel.visibleSnapshots.enumerated()), id: \.element.provider) { index, snapshot in
                if index > 0 { divider }
                let lowFuelTime = viewModel.lowFuelTime(snapshot.provider, now: Date())
                ProviderStripItem(snapshot: snapshot,
                                  accountName: viewModel.accountNames[snapshot.provider],
                                  alert: alerts.active[snapshot.provider],
                                  lowFuel: lowFuelTime != nil,
                                  horizontal: horizontal, extended: mode.extended, minimized: mode.minimized,
                                  lowFuelTime: lowFuelTime, resets: resets.state(for: snapshot),
                                  onUseReset: { useReset(snapshot) })
            }
            if viewModel.refreshCounter.updated != nil {
                if viewModel.visibleSnapshots.count > 1 { divider }
                age
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.15))
            .frame(width: horizontal ? 1 : (verticalWidth > 44 ? 54 : 26), height: horizontal ? Self.rowHeight : 1)
    }

    /// Fixed when horizontal, so the panel does not change size with the text.
    private var age: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(viewModel.refreshCounter.ageText(now: context.date) ?? "")
                .font(.system(size: 9)).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: horizontal ? 34 : nil, height: horizontal ? Self.rowHeight : nil)
        .frame(maxWidth: horizontal ? nil : .infinity)
    }
}

/// The pill on the edge band that shows the panel can move; shown while the pointer is inside.
private struct DragHandle: View {
    let horizontal: Bool
    let visible: Bool
    let lit: Bool

    var body: some View {
        let thickness: CGFloat = lit ? 6 : 5
        Capsule()
            .fill(.white)
            .frame(width: horizontal ? thickness : 16, height: horizontal ? 16 : thickness)
            .opacity(visible ? (lit ? 1 : 0.65) : 0)
            .animation(.easeOut(duration: 0.15), value: visible)
            .animation(.easeOut(duration: 0.15), value: lit)
    }
}

/// Views that do not report still pass the default into reduce, so keep the one real value.
private struct EdgeFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct PillFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}
