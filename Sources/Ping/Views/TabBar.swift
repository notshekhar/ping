import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Open requests as tabs above the editor; the selected tab merges into the editor below it.
struct TabBar: View {
    @Environment(AppState.self) private var state
    @ViewState private var frames: [String: CGRect] = [:]
    @ViewState private var dragging: String?
    @ViewState private var dragStartMid: CGFloat = 0
    @ViewState private var dragX: CGFloat = 0
    @ViewState private var stripWidth: CGFloat = .infinity
    @ViewState private var visibleWidth: CGFloat = 0

    static let height: CGFloat = 36
    static let tabHeight: CGFloat = 36

    private var overflowing: Bool { stripWidth.isFinite && stripWidth > visibleWidth + 1 }

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(state.tabs, id: \.path) { url in
                            TabItem(url: url, dragging: dragging == url.path)
                                .offset(x: dragging == url.path ? offset(for: url.path) : 0)
                                .zIndex(dragging == url.path ? 1 : 0)
                                .background(GeometryReader { g in
                                    Color.clear.preference(key: TabFrames.self, value: [url.path: g.frame(in: .named("tabbar"))])
                                })
                                .gesture(reorder(url))
                                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
                                .id(url.path)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(maxHeight: .infinity, alignment: .bottomLeading)
                    .background(GeometryReader { g in Color.clear.preference(key: StripWidth.self, value: g.size.width) })
                    .coordinateSpace(name: "tabbar")
                    .onPreferenceChange(TabFrames.self) { frames = $0 }
                    .onPreferenceChange(StripWidth.self) { stripWidth = $0 }
                    .animation(.snappy(duration: 0.2), value: state.tabs)
                }
                .scrollIndicators(.never)
                .frame(maxWidth: stripWidth)
                .background(GeometryReader { g in Color.clear.onAppear { visibleWidth = g.size.width }.onChange(of: g.size.width) { visibleWidth = g.size.width } })
                .layoutPriority(1)
                .onChange(of: state.selection) {
                    if dragging == nil, let s = state.selection { withAnimation(.snappy) { proxy.scrollTo(s.path, anchor: .center) } }
                }
            }
            if overflowing {
                TabOverflowMenu().padding(.horizontal, 4).transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .animation(.snappy(duration: 0.2), value: overflowing)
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

/// Every open tab in a menu, shown when the tabs don't fit.
private struct TabOverflowMenu: View {
    @Environment(AppState.self) private var state
    @ViewState private var hovering = false

    var body: some View {
        Menu {
            ForEach(state.tabs, id: \.path) { url in
                let r = state.request(at: url)
                let title = (r.map { "\(($0.type == "graphql" ? "gql" : $0.method).uppercased())  \($0.name)" }
                    ?? url.deletingPathExtension().lastPathComponent) + (r?.isDirty == true ? "  •" : "")
                Button { state.selection = url } label: {
                    if state.selection?.path == url.path { Label(title, systemImage: "checkmark") } else { Text(title) }
                }
            }
            Divider()
            Button("Close All Tabs") { state.closeTabs(state.tabs) }
        } label: {
            HStack(spacing: 3) {
                Text("\(state.tabs.count)").font(Theme.rounded(11, .semibold))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(hovering ? Theme.ink : Theme.mutedInk)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Theme.track : .clear))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .pointer()
        .onHover { hovering = $0 }
        .help("All open tabs")
    }
}

private struct StripWidth: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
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
        .padding(.leading, 16)
        .padding(.trailing, 34) // fixed slot for the close button
        .overlay(alignment: .trailing) { closeButton.padding(.trailing, 10) }
        .frame(minWidth: 130, idealWidth: idealWidth, maxWidth: 230)
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: TabBar.tabHeight)
        // The selected tab merges into the content below it.
        .background(
            Rectangle()
                .fill(selected ? Theme.canvas : hovering ? Theme.card : .clear)
                .shadow(color: .black.opacity(dragging ? 0.25 : 0), radius: 8, y: 2)
        )
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.faint).frame(width: 1).allowsHitTesting(false) }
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
        return w + 16 + 34 + 8 + 34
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
