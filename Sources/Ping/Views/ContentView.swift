import SwiftUI

/// The main window: custom sidebar + request workspace, no system toolbar.
struct ContentView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: state.sidebarWidth)
                .background(Theme.sidebar)
            ResizeHandle(axis: .horizontal, subtle: true) { delta in
                state.sidebarWidth = min(520, max(210, state.sidebarWidth + delta))
            }
            VStack(spacing: 0) {
            if !state.tabs.isEmpty { TabBar() }
            Group {
                if let (c, r) = state.selectedRequest {
                    RequestScreen(collection: c, request: r).id(r.fileURL)
                } else if state.collections.isEmpty {
                    WelcomeView()
                } else {
                    VStack(spacing: 0) {
                        TopBar(collection: state.activeCollection, request: nil)
                        EmptyState(symbol: "sidebar.left", title: "Pick a request",
                                   message: "Choose one from the sidebar, or press ⌘N to make a new one.")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if state.showTerminal, let c = state.activeCollection {
                TerminalPanel(directory: c.root, title: c.name)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            }
            .background(Theme.canvas)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowNotMovableByTitleBar())
        .foregroundStyle(Theme.ink)
        .tint(Theme.flame)
        .overlay(alignment: .top) {
            if state.showQuickOpen {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.18).ignoresSafeArea()
                        .onTapGesture { state.showQuickOpen = false }
                        .pointer()
                    QuickOpen().padding(.top, 70)
                }
                .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.15), value: state.showQuickOpen)
        .sheet(item: $state.scopeEditing) { edit in
            ScopeSettingsView(doc: edit.doc, collection: edit.collection).environment(state)
        }
        .sheet(isPresented: $state.showEnvironmentEditor, onDismiss: { state.environmentTarget = nil }) {
            if let c = state.environmentTarget ?? state.activeCollection { EnvironmentEditor(collection: c) }
        }
        .alert("Something went wrong", isPresented: Binding(get: { state.errorMessage != nil }, set: { if !$0 { state.errorMessage = nil } })) {
            Button("OK") { state.errorMessage = nil }
        } message: {
            Text(state.errorMessage ?? "")
        }
    }
}

/// The strip across the top of the workspace (sits in the hidden title bar).
struct TopBar: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection?
    let request: PingRequest?

    var body: some View {
        HStack(spacing: 10) {
            if let request {
                @Bindable var request = request
                // One line: collection / folders / editable request name
                HStack(spacing: 5) {
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { _, c in
                        Text(c).font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk).lineLimit(1).fixedSize()
                        Text("/").font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk.opacity(0.45))
                    }
                    TextField("Request name", text: $request.name)
                        .textFieldStyle(.plain)
                        .font(Theme.rounded(13, .semibold))
                        .frame(minWidth: 80)
                }
                .layoutPriority(1)
            } else {
                Text(collection?.name ?? "Ping").font(Theme.rounded(13, .semibold))
            }
            Spacer(minLength: 8)
            if let request, request.isDirty {
                TextAction(title: "Revert") { state.run { try request.revert() } }
                TextAction(title: "Save", prominent: true) { state.saveSelected() }.help("Save (⌘S)")
                Rectangle().fill(Theme.faint).frame(width: 1, height: 16)
            }
            if request != nil {
                CopyAsMenu(request: request)
            }
            MockPill()
            EnvironmentPill()
        }
        .padding(.horizontal, 16)
        .padding(.top, state.tabs.isEmpty ? 10 : 0)
        .frame(height: state.tabs.isEmpty ? 50 : 44)
        .background(TitleBarArea())
        .animation(.snappy, value: request?.isDirty)
    }

    private var crumbs: [String] {
        guard let request, let collection else { return [] }
        let rel = request.fileURL.deletingLastPathComponent().path.replacingOccurrences(of: collection.root.path, with: "")
        return [collection.name] + rel.split(separator: "/").map(String.init)
    }
}

/// Environment switcher as a capsule.
struct EnvironmentPill: View {
    @Environment(AppState.self) private var state
    @ViewState private var hovering = false

    var body: some View {
        if let c = state.activeCollection {
            Menu {
                Button { c.selectedEnvironmentName = nil } label: {
                    if c.selectedEnvironmentName == nil { Label("No Environment", systemImage: "checkmark") } else { Text("No Environment") }
                }
                if !c.environments.isEmpty { Divider() }
                ForEach(c.environments) { e in
                    Button { c.selectedEnvironmentName = e.name } label: {
                        if c.selectedEnvironmentName == e.name { Label(e.name, systemImage: "checkmark") } else { Text(e.name) }
                    }
                }
                Divider()
                Button("Manage Environments…") { state.showEnvironmentEditor = true }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(c.selectedEnvironmentName == nil ? AnyShapeStyle(Theme.mutedInk.opacity(0.4)) : AnyShapeStyle(Theme.success))
                        .frame(width: 7, height: 7)
                    Text(c.selectedEnvironmentName ?? "No Environment").font(Theme.rounded(12, .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.mutedInk)
                }
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(Capsule().fill(hovering ? Theme.fieldFocused : Theme.field))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .pointer()
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { hovering = $0 }
            .help("Environment for \(c.name)")
        }
    }
}

struct WelcomeView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 22) {
            PingGlyph(size: 76)
                .shadow(color: Theme.rose.opacity(0.35), radius: 18, y: 8)
            VStack(spacing: 6) {
                Text("Ping").font(Theme.rounded(34, .bold))
                Text("A fast, native API client.\nEvery request is a plain .yml file in a folder you choose.")
                    .font(Theme.rounded(14))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.mutedInk)
            }
            HStack(spacing: 10) {
                PrimaryButton(title: "Open Folder", height: 36) { state.openCollectionPanel() }
                PillButton(title: "New Collection", symbol: Icons.add) { state.createCollectionPanel() }
                    .scaleEffect(1.15)
            }
            VStack(alignment: .leading, spacing: 8) {
                tip("⌘↩", "Send the request")
                tip("⌘S", "Save to disk")
                tip("⌘N", "New request")
                tip("⌘E", "Environments")
            }
            .padding(16)
            .card(radius: 14)
            .padding(.top, 6)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tip(_ key: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text(key).font(Theme.rounded(11, .bold)).frame(width: 34, height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.cardStrong))
            Text(text).font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk)
        }
    }
}

/// "Copy as…" — cURL, fetch, Python, HTTPie, raw HTTP, URL.
struct CopyAsMenu: View {
    @Environment(AppState.self) private var state
    let request: PingRequest?
    @ViewState private var hovering = false

    var body: some View {
        Menu {
            ForEach(CodeExport.allCases) { kind in
                Button("Copy as \(kind.rawValue)") { state.copy(kind, request: request) }
                if kind == .curl { Divider() }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: Icons.curl).font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
            }
            .foregroundStyle(hovering ? Theme.ink : Theme.mutedInk)
            .padding(.horizontal, 8).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Theme.track : .clear))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .pointer()
        .onHover { hovering = $0 }
        .help("Copy as cURL, fetch, Python… (⇧⌘C copies cURL)")
    }
}
