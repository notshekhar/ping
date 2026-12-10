import AppKit
import SwiftUI

/// Collapsible tree for JSON / XML / YAML responses.
struct StructuredViewer: View {
    let tree: DataTree
    @ViewState private var expanded: Set<Int32> = []
    @ViewState private var rows: [Int32] = []
    @ViewState private var filter = ""
    @ViewState private var activeFilter = ""
    @ViewState private var selected: Int32?
    @ViewState private var copied: String?
    @ViewState private var didInit = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SearchField(text: $filter, prompt: "Filter keys and values")
                    .frame(maxWidth: 260)
                Spacer()
                Text("\(tree.nodes.count.formatted()) nodes").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                PillButton(title: "Expand", symbol: "arrow.up.and.line.horizontal.and.arrow.down") { expandAll() }
                PillButton(title: "Collapse", symbol: "arrow.down.and.line.horizontal.and.arrow.up") { collapseAll() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows, id: \.self) { i in
                        DataRowView(tree: tree, index: i,
                                    expanded: activeFilter.isEmpty ? expanded.contains(i) : true,
                                    selected: selected == i, query: activeFilter,
                                    toggle: { toggle(i) }, select: { selected = i },
                                    copy: copy)
                    }
                }
                .padding(.vertical, 6)
                .padding(.trailing, 8)
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            statusBar.padding(.horizontal, 16)
        }
        .onAppear(perform: initialize)
        .onChange(of: filter) {
            let f = filter
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { if f == filter { activeFilter = f; recompute() } }
        }
    }

    // MARK: Status bar: path of the selected node + copy actions

    @ViewBuilder private var statusBar: some View {
        HStack(spacing: 8) {
            if let s = selected {
                Text(tree.path(of: s)).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                if let copied { Text(copied).font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.success).transition(.opacity) }
                PillButton(title: "Path", symbol: Icons.link, compact: true) { copy(tree.path(of: s), "Path copied") }
                PillButton(title: "Value", symbol: Icons.copy, compact: true) { copy(valueText(s), "Value copied") }
            } else {
                Text("Click a row to see its path · right-click to copy").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                Spacer()
                if let copied { Text(copied).font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.success) }
            }
        }
        .frame(height: 38)
    }

    private func valueText(_ i: Int32) -> String {
        let n = tree.nodes[Int(i)]
        return n.isContainer ? tree.text(of: i) : n.value
    }

    private func copy(_ text: String, _ message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(.snappy) { copied = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(.snappy) { if copied == message { copied = nil } } }
    }

    // MARK: Expansion

    private func initialize() {
        guard !didInit else { return }
        didInit = true
        // Open the first two levels, but never more than a few hundred containers up front.
        var open = Set<Int32>()
        for (k, n) in tree.nodes.enumerated() where n.depth < 2 && n.isContainer {
            open.insert(Int32(k))
            if open.count > 400 { break }
        }
        expanded = open
        recompute()
    }

    private func toggle(_ i: Int32) {
        if !activeFilter.isEmpty { return }
        if expanded.contains(i) { expanded.remove(i) } else { expanded.insert(i) }
        recompute()
    }

    private func expandAll() {
        expanded = Set(tree.nodes.indices.filter { tree.nodes[$0].isContainer }.map { Int32($0) })
        recompute()
    }

    private func collapseAll() {
        expanded = tree.nodes.isEmpty ? [] : [0]
        recompute()
    }

    /// Flattens the visible part of the tree (or the filter matches + their ancestors).
    private func recompute() {
        guard !tree.nodes.isEmpty else { rows = []; return }
        var out: [Int32] = []
        if activeFilter.isEmpty {
            var stack: [Int32] = [0]
            while let i = stack.popLast() {
                out.append(i)
                let n = tree.nodes[Int(i)]
                if expanded.contains(i), !Self.isInline(tree, i) { stack.append(contentsOf: n.children.reversed()) }
            }
        } else {
            let q = activeFilter.lowercased()
            var keep = [Bool](repeating: false, count: tree.nodes.count)
            for (k, n) in tree.nodes.enumerated()
            where (n.key?.lowercased().contains(q) ?? false) || (!n.isContainer && n.value.lowercased().contains(q)) {
                var p = Int32(k)
                while p >= 0, !keep[Int(p)] { keep[Int(p)] = true; p = tree.nodes[Int(p)].parent }
            }
            var stack: [Int32] = keep[0] ? [0] : []
            while let i = stack.popLast() {
                out.append(i)
                if !Self.isInline(tree, i) { stack.append(contentsOf: tree.nodes[Int(i)].children.reversed().filter { keep[Int($0)] }) }
                if out.count > 20_000 { break }
            }
        }
        rows = out
    }

    /// An XML element whose only content is text is shown on one line.
    static func isInline(_ tree: DataTree, _ i: Int32) -> Bool {
        let n = tree.nodes[Int(i)]
        return n.kind == .element && n.children.count == 1 && tree.nodes[Int(n.children[0])].kind == .text
    }
}

private struct DataRowView: View {
    @Environment(AppState.self) private var state
    let tree: DataTree
    let index: Int32
    let expanded: Bool
    let selected: Bool
    let query: String
    let toggle: () -> Void
    let select: () -> Void
    let copy: (String, String) -> Void
    @ViewState private var hovering = false

    private var node: DataNode { tree.nodes[Int(index)] }
    private var inline: Bool { StructuredViewer.isInline(tree, index) }
    private var container: Bool { node.isContainer && !inline }
    private var link: URL? { !node.isContainer && (node.kind == .string || node.kind == .text) ? LinkDetector.url(from: node.value) : nil }

    var body: some View {
        HStack(spacing: 5) {
            Group {
                if container {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(Theme.mutedInk)
                } else {
                    Color.clear
                }
            }
            .frame(width: 12)
            keyView
            valueView
            Spacer(minLength: 0)
        }
        .font(Theme.mono(12))
        .padding(.leading, CGFloat(node.depth) * 16 + 8)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(selected ? Theme.track : hovering ? Theme.card : .clear)
            .padding(.horizontal, 4))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            if let link, NSEvent.modifierFlags.contains(.command) { state.linkPreview = LinkPreview(url: link); return }
            select()
            if container { toggle() }
        }
        .pointer()
        .help(link == nil ? "" : "⌘-click to preview")
        .contextMenu {
            if let link {
                Button("Preview Link") { state.linkPreview = LinkPreview(url: link) }
                Button("Open Link in Browser") { NSWorkspace.shared.open(link) }
                Divider()
            }
            Button("Copy Value") { copy(node.isContainer ? tree.text(of: index) : node.value, "Value copied") }
            Button("Copy Path") { copy(tree.path(of: index), "Path copied") }
            if let k = node.key { Button("Copy Key") { copy(k, "Key copied") } }
        }
    }

    @ViewBuilder private var keyView: some View {
        switch node.kind {
        case .element:
            Text("<" + (node.key ?? "") + ">").foregroundStyle(Color(nsColor: Palette.jsonKey))
        case .attribute:
            Text("@" + (node.key ?? "")).foregroundStyle(Color(nsColor: Palette.jsonLiteral))
            Text("=").foregroundStyle(Theme.mutedInk)
        default:
            if let k = node.key {
                if node.parent >= 0 && tree.nodes[Int(node.parent)].kind == .array {
                    EmptyView()
                } else {
                    Text(tree.format == .json ? "\"\(k)\"" : k).foregroundStyle(Color(nsColor: Palette.jsonKey))
                    Text(":").foregroundStyle(Theme.mutedInk)
                }
            } else if node.parent >= 0, tree.nodes[Int(node.parent)].kind == .array {
                Text("\(tree.nodes[Int(node.parent)].children.firstIndex(of: index) ?? 0)")
                    .foregroundStyle(Theme.mutedInk.opacity(0.7))
                Text(":").foregroundStyle(Theme.mutedInk.opacity(0.7))
            }
        }
    }

    @ViewBuilder private var valueView: some View {
        if inline {
            Text(tree.nodes[Int(node.children[0])].value).foregroundStyle(Theme.ink).lineLimit(1)
        } else if container {
            let count = node.children.count
            switch node.kind {
            case .object: summary(expanded ? "{" : "{ … }", "\(count) \(count == 1 ? "key" : "keys")")
            case .array: summary(expanded ? "[" : "[ … ]", "\(count) \(count == 1 ? "item" : "items")")
            default: summary(expanded ? "" : "…", "\(count)")
            }
        } else {
            switch node.kind {
            case .string where tree.format == .json:
                Text("\"\(node.value)\"").foregroundStyle(Color(nsColor: Palette.jsonString)).lineLimit(1)
                    .underline(hovering && link != nil)
            case .string, .attribute:
                Text(node.value).foregroundStyle(Color(nsColor: Palette.jsonString)).lineLimit(1)
                    .underline(hovering && link != nil)
            case .number:
                Text(node.value).foregroundStyle(Color(nsColor: Palette.jsonNumber))
            case .bool, .null:
                Text(node.value).foregroundStyle(Color(nsColor: Palette.jsonLiteral))
            case .object where node.children.isEmpty:
                Text("{}").foregroundStyle(Theme.mutedInk)
            case .array where node.children.isEmpty:
                Text("[]").foregroundStyle(Theme.mutedInk)
            default:
                Text(node.value).foregroundStyle(Theme.ink).lineLimit(1)
            }
        }
    }

    private func summary(_ bracket: String, _ count: String) -> some View {
        HStack(spacing: 6) {
            Text(bracket).foregroundStyle(Theme.mutedInk)
            Text(count).font(Theme.rounded(10.5, .semibold)).foregroundStyle(Theme.mutedInk)
                .padding(.horizontal, 6).frame(height: 16)
                .background(Capsule().fill(Theme.track))
        }
    }
}
