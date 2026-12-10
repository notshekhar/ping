import SwiftUI

/// The main window: custom sidebar + request workspace, no system toolbar.
struct ContentView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
            TopBar(collection: state.selectedRequest?.0 ?? state.activeCollection, request: state.selectedRequest?.1)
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
                            EmptyState(symbol: "sidebar.left", title: "Pick a request",
                                       message: "Choose one from the sidebar, or press ⌘N to make a new one.")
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
            StatusBar()
        }
        .ignoresSafeArea(.container, edges: .top)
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
        .sheet(item: $state.linkPreview) { preview in
            LinkPreviewSheet(url: preview.url).environment(state)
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

/// The window toolbar: traffic lights and collection actions over the sidebar, then the request's path,
/// name and actions over the editor. All of its empty space drags the window.
struct TopBar: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection?
    let request: PingRequest?

    static let height: CGFloat = 40

    var body: some View {
        HStack(spacing: 0) {
            HStack {
                Spacer()
                CollectionAddMenu()
            }
            .padding(.horizontal, 12)
            .frame(width: state.sidebarWidth + 1)
            workspace.padding(.horizontal, 16)
        }
        .frame(height: Self.height)
        .background(TitleBarArea())
        .background(TrafficLightsCentered(height: Self.height))
        .background(Theme.sidebar)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.faint).frame(height: 1).allowsHitTesting(false) }
        .animation(.snappy, value: request?.isDirty)
    }

    private var workspace: some View {
        HStack(spacing: 10) {
            if let request {
                HStack(spacing: 5) {
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { _, c in
                        Text(c).font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk).lineLimit(1).fixedSize()
                        Text("/").font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk.opacity(0.45))
                    }
                    RequestNameButton(request: request)
                }
                .layoutPriority(1)
            } else {
                Text(collection?.name ?? "Ping").font(Theme.rounded(13, .semibold))
            }
            Spacer(minLength: 8)
            if let request, request.isDirty {
                TextAction(title: "Revert") { state.run { try request.revert() } }
                TextAction(title: "Save", prominent: true) { state.saveSelected() }.help("Save (⌘S)")
            }
        }
    }

    private var crumbs: [String] {
        guard let request, let collection else { return [] }
        let rel = request.fileURL.deletingLastPathComponent().path.replacingOccurrences(of: collection.root.path, with: "")
        return [collection.name] + rel.split(separator: "/").map(String.init)
    }
}

/// The request name in the toolbar; clicking it opens a popover to rename the request.
struct RequestNameButton: View {
    @Environment(AppState.self) private var state
    let request: PingRequest
    @ViewState private var hovering = false
    @ViewState private var renaming = false
    @ViewState private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        Button { draft = request.name; renaming = true } label: {
            Text(request.name)
                .font(Theme.rounded(13, .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering || renaming ? Theme.track : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointer()
        .onHover { hovering = $0 }
        .help("Rename")
        .popover(isPresented: $renaming, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Rename request").font(Theme.rounded(11, .bold)).foregroundStyle(Theme.mutedInk)
                TextField("Request name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(Theme.rounded(13, .semibold))
                    .padding(.horizontal, 8)
                    .frame(width: 280, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.field))
                    .focused($focused)
                    .onSubmit(commit)
                    .onKeyPress(.escape) { renaming = false; return .handled }
                HStack {
                    Spacer()
                    TextAction(title: "Cancel") { renaming = false }
                    TextAction(title: "Rename", prominent: true, action: commit)
                }
            }
            .padding(14)
            .onAppear { focused = true }
        }
    }

    private func commit() {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = false
        guard !name.isEmpty, name != request.name else { return }
        let hadOtherEdits = request.isDirty
        request.name = name
        if !hadOtherEdits { state.saveSelected() }
    }
}

struct CollectionAddMenu: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Menu {
            Button("Open Folder…") { state.openCollectionPanel() }
            Button("New Collection…") { state.createCollectionPanel() }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.mutedInk)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .pointer()
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Open or create a collection")
    }
}

/// The active collection's environment.
struct EnvironmentPicker: View {
    @Environment(AppState.self) private var state
    var compact = false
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
                HStack(spacing: 8) {
                    Circle()
                        .fill(c.selectedEnvironmentName == nil ? AnyShapeStyle(Theme.mutedInk.opacity(0.4)) : AnyShapeStyle(Theme.success))
                        .frame(width: 7, height: 7)
                    Text(c.selectedEnvironmentName ?? "No Environment")
                        .font(Theme.rounded(12.5, .semibold))
                        .foregroundStyle(c.selectedEnvironmentName == nil ? Theme.mutedInk : Theme.ink)
                        .lineLimit(1)
                    if !compact, state.collections.count > 1 {
                        Text(c.name).font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.mutedInk)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 24 : 30, maxHeight: compact ? 24 : 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.fieldFocused : Theme.field))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .pointer()
            .menuIndicator(.hidden)
            .fixedSize(horizontal: compact, vertical: false)
            .frame(maxWidth: compact ? nil : .infinity)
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
