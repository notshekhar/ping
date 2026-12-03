import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Open requests as tabs across the top of the workspace (Bruno-style).
/// Tabs sit on the bottom edge; the strip above them and the empty space after them drag the window.
struct TabBar: View {
    @Environment(AppState.self) private var state
    @ViewState private var frames: [String: CGRect] = [:]
    @ViewState private var dragging: String?
    @ViewState private var dragStartMid: CGFloat = 0
    @ViewState private var dragX: CGFloat = 0

    static let height: CGFloat = 40
    static let tabHeight: CGFloat = 31

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(state.tabs, id: \.path) { url in
                            VStack(spacing: 0) {
                                TabItem(url: url, dragging: dragging == url.path)
                                    .offset(x: dragging == url.path ? offset(for: url.path) : 0)
                                    .zIndex(dragging == url.path ? 1 : 0)
                                    .background(GeometryReader { g in
                                        Color.clear.preference(key: TabFrames.self, value: [url.path: g.frame(in: .named("tabbar"))])
                                    })
                                    .gesture(reorder(url))
                            }
                            // The strip above each tab drags the window; it takes the tab's width, nothing more.
                            .padding(.top, Self.height - Self.tabHeight)
                            .background(alignment: .top) { TitleBarArea().frame(height: Self.height - Self.tabHeight) }
                            .fixedSize(horizontal: true, vertical: false)
                            .zIndex(dragging == url.path ? 1 : 0)
                            .id(url.path)
                        }
                        TitleBarArea().frame(minWidth: 60, maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.leading, 6)
                    .frame(minWidth: geo.size.width, maxHeight: .infinity, alignment: .bottomLeading)
                    .coordinateSpace(name: "tabbar")
                    .onPreferenceChange(TabFrames.self) { frames = $0 }
                }
                .scrollIndicators(.never)
                .onChange(of: state.selection) {
                    if dragging == nil, let s = state.selection { withAnimation(.snappy) { proxy.scrollTo(s.path, anchor: .center) } }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(Theme.sidebar)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.faint).frame(height: 1).allowsHitTesting(false) }
    }

    /// Where the dragged tab is drawn relative to its current slot.
    private func offset(for path: String) -> CGFloat {
        guard let f = frames[path] else { return dragX }
        return dragStartMid + dragX - f.midX
    }

    /// Drag a tab sideways; it swaps with a neighbour once it passes that neighbour's midpoint.
    private func reorder(_ url: URL) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("tabbar"))
            .onChanged { v in
                if dragging != url.path {
                    dragging = url.path
                    dragStartMid = frames[url.path]?.midX ?? v.startLocation.x
                    state.selection = url
                }
                dragX = v.translation.width
                let center = dragStartMid + dragX
                guard let i = state.tabs.firstIndex(where: { $0.path == url.path }) else { return }
                if i + 1 < state.tabs.count, let next = frames[state.tabs[i + 1].path], center > next.midX {
                    withAnimation(.snappy(duration: 0.18)) { state.tabs.swapAt(i, i + 1) }
                } else if i > 0, let prev = frames[state.tabs[i - 1].path], center < prev.midX {
                    withAnimation(.snappy(duration: 0.18)) { state.tabs.swapAt(i, i - 1) }
                }
            }
            .onEnded { _ in
                withAnimation(.snappy(duration: 0.2)) { dragging = nil; dragX = 0 }
            }
    }
}

private struct TabFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

private struct TabItem: View {
    @Environment(AppState.self) private var state
    let url: URL
    var dragging = false
    @ViewState private var hovering = false
    @ViewState private var closeHover = false

    private var request: PingRequest? { state.request(at: url) }
    private var selected: Bool { state.selection?.path == url.path }

    var body: some View {
        HStack(spacing: 8) {
            if let r = request {
                MethodBadge(method: r.type == "graphql" ? "gql" : r.method, compact: true)
                Text(r.name)
            } else {
                Text(url.deletingPathExtension().lastPathComponent).foregroundStyle(Theme.mutedInk)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .font(Theme.rounded(12, selected ? .semibold : .medium))
        .foregroundStyle(selected ? Theme.ink : Theme.mutedInk)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 14)
        .padding(.trailing, 30) // fixed slot for the close button
        .overlay(alignment: .trailing) { closeButton.padding(.trailing, 8) }
        .frame(minWidth: 130, idealWidth: idealWidth, maxWidth: 230)
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: TabBar.tabHeight)
        // Rounded top; the selected tab merges into the content below it.
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 8, style: .continuous)
                .fill(selected ? Theme.canvas : hovering ? Theme.card : .clear)
                .shadow(color: .black.opacity(dragging ? 0.25 : 0), radius: 8, y: 2)
        )
        .overlay(alignment: .bottom) {
            if selected { Rectangle().fill(Theme.canvas).frame(height: 1).offset(y: 1) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { state.selection = url }
        .pointer()
        .onMiddleClick { state.closeTab(url) }
        .contextMenu {
            Button("Close Tab") { state.closeTab(url) }
            Button("Close Other Tabs") { state.closeOtherTabs(url) }
            Button("Close Tabs to the Right") { state.closeTabsToRight(of: url) }
            Button("Close All Tabs") { state.closeTabs(state.tabs) }
            Divider()
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        .help(url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
    }

    /// Width that fits the label (clamped by min/max above).
    private var idealWidth: CGFloat {
        let name = request?.name ?? url.deletingPathExtension().lastPathComponent
        let w = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width
        return w + 14 + 30 + 8 + 34
    }

    @ViewBuilder private var closeButton: some View {
        let dirty = request?.isDirty ?? false
        Button { state.closeTab(url) } label: {
            ZStack {
                if dirty && !hovering {
                    Circle().fill(Theme.ink.opacity(0.55)).frame(width: 7, height: 7)
                } else if hovering || selected {
                    Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.mutedInk)
                }
            }
            .frame(width: 18, height: 18)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(closeHover ? Theme.track : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointer()
        .onHover { closeHover = $0 }
        .help(dirty ? "Unsaved changes · close" : "Close (⌘W)")
    }
}

// MARK: - Middle click

private struct MiddleClick: NSViewRepresentable {
    let action: () -> Void
    func makeNSView(context: Context) -> NSView { V(action) }
    func updateNSView(_ v: NSView, context: Context) { (v as? V)?.action = action }

    final class V: NSView {
        var action: () -> Void
        init(_ a: @escaping () -> Void) { action = a; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { action() } }
        // Let normal clicks fall through to SwiftUI.
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .otherMouseUp || NSApp.currentEvent?.type == .otherMouseDown ? super.hitTest(point) : nil
        }
    }
}

extension View {
    func onMiddleClick(_ action: @escaping () -> Void) -> some View { overlay(MiddleClick(action: action)) }
}
