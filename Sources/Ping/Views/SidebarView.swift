import AppKit
import SwiftUI

/// Sidebar metrics, kept in one place so every row lines up.
private enum SB {
    static let gutter: CGFloat = 10      // outer horizontal inset of rows
    static let indent: CGFloat = 14      // per nesting level
    static let rowHeight: CGFloat = 26
    static let methodWidth: CGFloat = 40   // request method column
    static let folderIcon: CGFloat = 20    // folder glyph column
    static let disclosure: CGFloat = 16    // chevron column
}

struct SidebarView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @ViewState private var filter = ""

    var body: some View {
        VStack(spacing: 0) {
            // Traffic-light row doubles as the title bar.
            HStack {
                Spacer()
                addMenu
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(TitleBarArea())

            SidebarSearch(text: $filter)
                .onChange(of: filter) { state.filterActive = !filter.isEmpty; state.searchCollapsed = [] }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            HStack(spacing: 2) {
                Text("COLLECTIONS").font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk.opacity(0.8))
                Spacer()
                IconButton(symbol: "arrow.up.and.line.horizontal.and.arrow.down", help: "Expand all folders", size: 20) {
                    withAnimation(.snappy(duration: 0.2)) { state.setAllFolders(expanded: true) }
                }
                IconButton(symbol: "arrow.down.and.line.horizontal.and.arrow.up", help: "Collapse all folders", size: 20) {
                    withAnimation(.snappy(duration: 0.2)) { state.setAllFolders(expanded: false) }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(height: 24)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(state.collections) { c in
                        CollectionRow(collection: c)
                        if state.isExpanded(c.root.path) {
                            let rows = visibleRows(c)
                            if rows.isEmpty, !c.isLoading {
                                Text(filter.isEmpty ? "No requests yet — ⌘N" : "No matches")
                                    .font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
                                    .padding(.leading, SB.gutter + SB.indent + SB.disclosure + 6).frame(height: SB.rowHeight)
                            }
                            ForEach(rows, id: \.node.id) { row in
                                TreeRow(node: row.node, collection: c, depth: row.depth)
                            }
                        }
                    }
                }
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)

            footer
        }
    }

    struct Row { let node: TreeNode; let depth: Int }

    /// The tree flattened to the rows that are currently expanded (and match the filter).
    private func visibleRows(_ c: PingCollection) -> [Row] {
        var out: [Row] = []
        func add(_ nodes: [TreeNode], _ depth: Int) {
            for n in nodes {
                out.append(Row(node: n, depth: depth))
                if n.kind == .folder, state.isExpanded(n.id.path) { add(n.children ?? [], depth + 1) }
            }
        }
        add(Self.filtered(c.nodes, filter, root: c.root), 1)
        return out
    }

    /// Multi-word fuzzy filter (same rules as ⌘P): every word must match the request's name (fuzzy),
    /// its file / folder path or its URL. A folder whose name matches every word shows with all its contents.
    /// Words containing "/" match paths (`external/`, `external/google`).
    static func filtered(_ nodes: [TreeNode], _ filter: String, root: URL? = nil) -> [TreeNode] {
        let terms = filter.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return nodes }
        func rel(_ url: URL) -> String {
            guard let root else { return url.path.lowercased() }
            return String(url.path.dropFirst(root.path.count + 1)).lowercased()
        }
        /// Fuzzy, but word-aware: each matched letter must start a word or continue the same word as the
        /// previous matched letter. "crt pg" → "cart page", "gpbp" → "get profile by phone",
        /// but "cart" ≠ "create price list" (letters scattered across words).
        func fuzzy(_ term: String, _ text: String) -> Bool {
            guard term.count >= 2 else { return false }
            let t = Array(text)
            var word = [Int](repeating: 0, count: t.count), start = [Bool](repeating: false, count: t.count)
            var w = 0
            for k in t.indices {
                let alnum = t[k].isLetter || t[k].isNumber
                let prevAlnum = k > 0 && (t[k - 1].isLetter || t[k - 1].isNumber)
                if alnum && !prevAlnum { w += 1; start[k] = true }
                word[k] = w
            }
            // Greedy left-to-right, preferring a continuation of the current word, else the next word start.
            var pos = 0, last = -1
            for ch in term {
                var found = -1
                var k = pos
                while k < t.count {
                    if t[k] == ch && (start[k] || (last >= 0 && word[k] == word[last])) { found = k; break }
                    if last >= 0 && word[k] != word[last] && !start[k] {
                        // left the current word mid-way: only a word start can continue now
                    }
                    k += 1
                }
                guard found >= 0 else { return false }
                last = found; pos = found + 1
            }
            return true
        }

        // Per word: if it appears literally anywhere, match it literally; otherwise allow fuzzy (abbreviations).
        var haystacks: [String] = []
        func collect(_ ns: [TreeNode]) {
            for n in ns {
                if let r = n.request { haystacks.append(r.name.lowercased() + " " + rel(n.id) + " " + r.url.lowercased()) }
                else { haystacks.append(n.name.lowercased()); collect(n.children ?? []) }
            }
        }
        collect(nodes)
        let literal = Set(terms.filter { t in haystacks.contains { $0.contains(t) } })
        func requestMatches(_ n: TreeNode) -> Bool {
            let name = (n.request?.name ?? n.name).lowercased()
            let path = rel(n.id), url = n.request?.url.lowercased() ?? ""
            return terms.allSatisfy { term in
                if term.contains("/") { return path.contains(term) || ("/" + path).contains(term) }
                if name.contains(term) || path.contains(term) || url.contains(term) { return true }
                return !literal.contains(term) && fuzzy(term, name)
            }
        }
        func folderMatches(_ n: TreeNode) -> Bool {
            let name = n.name.lowercased(), path = rel(n.id) + "/"
            return terms.allSatisfy { term in
                term.contains("/") ? (path.contains(term) || ("/" + path).contains(term)) : name.contains(term)
            }
        }
        func walk(_ nodes: [TreeNode]) -> [TreeNode] {
            nodes.compactMap { n in
                if n.kind == .request { return requestMatches(n) ? n : nil }
                if folderMatches(n) { return n }
                let kids = walk(n.children ?? [])
                guard !kids.isEmpty else { return nil }
                return TreeNode(id: n.id, name: n.name, kind: .folder, seq: n.seq, children: kids)
            }
        }
        return walk(nodes)
    }

    private var addMenu: some View {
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

    private var footer: some View {
        HStack(spacing: 4) {
            FooterButton(symbol: Icons.history, title: "History", count: state.history.entries.count) {
                NSApp.activate(ignoringOtherApps: true); openWindow(id: "history")
            }
            FooterButton(symbol: Icons.terminal, title: "Terminal", active: state.showTerminal) {
                withAnimation(.snappy) { state.showTerminal.toggle() }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

// MARK: - Search

private struct SidebarSearch: View {
    @Binding var text: String
    @Environment(AppState.self) private var state
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.mutedInk)
            TextField("Filter", text: $text)
                .textFieldStyle(.plain)
                .font(Theme.rounded(12.5))
                .focused($focused)
                .onKeyPress(.escape) { text = ""; focused = false; return .handled }
            if text.isEmpty {
                Button { state.showQuickOpen = true } label: {
                    Text("⌘P").font(Theme.rounded(10, .semibold)).foregroundStyle(Theme.mutedInk)
                        .padding(.horizontal, 5).frame(height: 16)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.track))
                }
                .buttonStyle(.plain)
                .pointer()
                .help("Search all requests (⌘P)")
            } else {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.mutedInk.opacity(0.7))
                }
                .buttonStyle(.plain)
                .pointer()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(focused ? Theme.fieldFocused : Theme.field))
    }
}

// MARK: - Rows

private struct CollectionRow: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection
    @ViewState private var hovering = false

    private var expanded: Bool { state.isExpanded(collection.root.path) }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8.5, weight: .bold))
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .foregroundStyle(Theme.mutedInk)
                .frame(width: SB.disclosure)
            Text(collection.name).font(Theme.rounded(12.5, .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            if collection.isLoading {
                ProgressView().controlSize(.mini)
            } else if hovering {
                rowAction("plus", "New request") { state.run { state.selection = try collection.newRequest(in: collection.root) } }
                Menu { collectionMenu } label: {
                    Image(systemName: "ellipsis").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.mutedInk)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .pointer()
                .help("More")
            } else {
                Text(collection.requestCount.formatted()).font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk.opacity(0.8))
            }
        }
        .padding(.horizontal, 6)
        .frame(height: SB.rowHeight)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Theme.card : .clear))
        .padding(.horizontal, SB.gutter - 6)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy(duration: 0.2)) { state.toggleExpanded(collection.root.path) } }
        .pointer()
        .onHover { hovering = $0 }
        .contextMenu { collectionMenu }
        .padding(.top, 2)
    }

    private func rowAction(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.mutedInk)
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .pointer()
        .help(help)
    }

    @ViewBuilder private var collectionMenu: some View {
        Button("New Request") { state.run { state.selection = try collection.newRequest(in: collection.root) } }
        Button("New WebSocket") { state.run { state.selection = try collection.newRequest(in: collection.root, type: "websocket") } }
        Button("New UDP") { state.run { state.selection = try collection.newRequest(in: collection.root, type: "udp") } }
        Button("New Folder") { state.run { try collection.newFolder(in: collection.root) } }
        Divider()
        RunMenuItem(collection: collection, scope: collection.root)
        MockMenuItems(collection: collection)
        Button("Collection Settings…") { state.editSettings(of: collection.root, in: collection) }
        Divider()
        Button("Expand All Folders") { withAnimation(.snappy(duration: 0.2)) { state.setAllFolders(expanded: true, in: collection) } }
        Button("Collapse All Folders") { withAnimation(.snappy(duration: 0.2)) { state.setAllFolders(expanded: false, in: collection) } }
        Divider()
        Button("Environments…") { state.editEnvironments(of: collection) }
        Button("Open in Terminal") { state.showTerminal = true }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([collection.root]) }
        Button("Reload from Disk") { collection.reloadInBackground() }
        Divider()
        Button("Close Collection") { state.close(collection) }
    }
}

private struct TreeRow: View {
    @Environment(AppState.self) private var state
    let node: TreeNode
    let collection: PingCollection
    let depth: Int
    @ViewState private var hovering = false

    private var isSelected: Bool { state.selection.map { $0.path == node.id.path } ?? false }
    private var expanded: Bool { state.isExpanded(node.id.path) }

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: CGFloat(depth) * SB.indent)
            // Disclosure slot
            Group {
                if node.kind == .folder {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(Theme.mutedInk)
                } else {
                    Color.clear
                }
            }
            .frame(width: SB.disclosure)
            // Icon slot: folder glyph or method, same left edge at every level
            Group {
                if let r = node.request {
                    Text(Self.methodLabel(r))
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(r.isSocket ? Theme.info : Theme.method(r.type == "graphql" ? "gql" : r.method))
                } else {
                    Image(systemName: expanded ? "folder" : "folder.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.mutedInk)
                }
            }
            .frame(width: node.kind == .folder ? SB.folderIcon : SB.methodWidth, alignment: .leading)
            Text(node.request?.name ?? node.name)
                .font(Theme.rounded(12.5, isSelected ? .medium : .regular))
                .foregroundStyle(Theme.ink.opacity(isSelected ? 1 : 0.9))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if let r = node.request {
                if r.isSending { ProgressView().controlSize(.mini) }
                else if r.isDirty { Circle().fill(Theme.ink.opacity(0.5)).frame(width: 6, height: 6).help("Unsaved changes") }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: SB.rowHeight)
        .background(alignment: .leading) { guides }
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isSelected ? Theme.track : hovering ? Theme.card : .clear))
        .padding(.horizontal, SB.gutter - 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        .pointer()
        .onHover { hovering = $0 }
        .contextMenu { menu }
    }

    /// Faint vertical indent guides through each ancestor's chevron (VS Code-style).
    private var guides: some View {
        ZStack(alignment: .leading) {
            ForEach(0..<depth, id: \.self) { level in
                Rectangle().fill(Theme.hairline)
                    .frame(width: 1, height: SB.rowHeight)
                    .offset(x: 6 + CGFloat(level) * SB.indent + SB.disclosure / 2)
            }
        }
    }

    private static func methodLabel(_ r: PingRequest) -> String {
        if r.type == "graphql" { return "GQL" }
        if r.type == "websocket" { return r.socketIO ? "SIO" : "WS" }
        if r.type == "udp" { return "UDP" }
        let m = r.method.uppercased()
        return ["DELETE": "DEL", "OPTIONS": "OPT", "PATCH": "PATCH"][m] ?? m
    }

    private func tap() {
        if node.kind == .folder {
            withAnimation(.snappy(duration: 0.2)) { state.toggleExpanded(node.id.path) }
        } else {
            state.selection = node.id
        }
    }

    @ViewBuilder private var menu: some View {
        let dir = node.kind == .folder ? node.id : node.id.deletingLastPathComponent()
        Button("New Request") { state.run { state.selection = try collection.newRequest(in: dir) } }
        Button("New WebSocket") { state.run { state.selection = try collection.newRequest(in: dir, type: "websocket") } }
        Button("New UDP") { state.run { state.selection = try collection.newRequest(in: dir, type: "udp") } }
        Button("New Folder") { state.run { try collection.newFolder(in: dir) } }
        if let r = node.request {
            Button("Duplicate") { state.run { state.selection = try collection.duplicate(r) } }
            Menu("Copy as") {
                ForEach(CodeExport.allCases) { kind in Button(kind.rawValue) { state.copy(kind, request: r) } }
            }
        } else {
            Divider()
            RunMenuItem(collection: collection, scope: node.id)
            Button("Folder Settings…") { state.editSettings(of: node.id, in: collection) }
        }
        Divider()
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.id]) }
        Divider()
        Button("Move to Trash", role: .destructive) {
            state.run {
                try collection.delete(node.id)
                state.tabs.removeAll { $0.path == node.id.path || $0.path.hasPrefix(node.id.path + "/") }
                if let s = state.selection, s.path == node.id.path || s.path.hasPrefix(node.id.path + "/") { state.selection = state.tabs.first }
            }
        }
    }
}

private struct FooterButton: View {
    let symbol: String
    let title: String
    var count: Int = 0
    var active = false
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                Text(title).font(Theme.rounded(12))
                if count > 0 { Text(count.formatted()).font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk.opacity(0.8)) }
            }
            .foregroundStyle(active ? Theme.ink : Theme.mutedInk)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(active ? Theme.track : hovering ? Theme.card : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointer()
        .onHover { hovering = $0 }
    }
}

/// "Run…" — opens the runner for a collection or folder.
private struct RunMenuItem: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    let collection: PingCollection
    let scope: URL

    var body: some View {
        Button("Run…") {
            state.runner = RunnerState(collection: collection, scope: scope)
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "runner")
        }
    }
}
