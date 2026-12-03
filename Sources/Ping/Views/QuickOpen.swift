import AppKit
import SwiftUI

/// ⌘P: fuzzy-find any request by path, title, URL or docs. Results are shown as paths, VS Code-style.
struct QuickOpen: View {
    @Environment(AppState.self) private var state
    @ViewState private var query = ""
    @ViewState private var items: [SearchItem] = []
    @ViewState private var rows: [SearchResult] = []
    @ViewState private var cursor = 0
    @ViewState private var searching: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.mutedInk)
                TextField("Search requests by path, name, URL or docs", text: $query)
                    .textFieldStyle(.plain)
                    .font(Theme.rounded(15))
                    .focused($focused)
                    .onSubmit(openSelected)
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            Rectangle().fill(Theme.hairline).frame(height: 1)

            if rows.isEmpty {
                Text(query.isEmpty ? "No open or recent requests yet" : "No matching requests")
                    .font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk)
                    .frame(maxWidth: .infinity).frame(height: 64)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if query.isEmpty {
                                Text("RECENT").font(Theme.rounded(9.5, .bold)).foregroundStyle(Theme.mutedInk)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 2)
                            }
                            ForEach(rows.indices, id: \.self) { i in
                                ResultRow(result: rows[i], selected: i == cursor)
                                    .equatable()
                                    .id(i)
                                    .contentShape(Rectangle())
                                    .onTapGesture { cursor = i; openSelected() }
                                    .pointer()
                                    .onHover { inside in
                                        // Only a real mouse move selects — not rows scrolling under a still pointer.
                                        if inside, NSApp.currentEvent?.type == .mouseMoved, cursor != i { cursor = i }
                                    }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .frame(maxHeight: 420)
                    .onChange(of: cursor) { proxy.scrollTo(cursor) }
                }
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            HStack(spacing: 14) {
                hint("↑↓", "navigate"); hint("↩", "open"); hint("esc", "close")
                Spacer()
                Text("\(items.count.formatted()) requests").font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk)
            }
            .padding(.horizontal, 16)
            .frame(height: 30)
        }
        .frame(width: 680)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
        .onAppear {
            items = state.quickSearchIndex()
            rows = recentRows()
            focused = true
        }
        .onChange(of: query) { search() }
        .onDisappear { searching?.cancel() }
    }

    // MARK: Search (debounced, off the main thread, latest query wins)

    private func search() {
        searching?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { rows = recentRows(); cursor = 0; return }
        let snapshot = items
        searching = Task {
            try? await Task.sleep(nanoseconds: 35_000_000)
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .userInitiated) { QuickSearch.search(q, in: snapshot, limit: 50) }.value
            guard !Task.isCancelled, q == query.trimmingCharacters(in: .whitespaces) else { return }
            rows = found
            cursor = 0
        }
    }

    /// Empty query: current + open tabs, then recently sent requests.
    private func recentRows() -> [SearchResult] {
        let byPath = Dictionary(items.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        var out: [SearchResult] = []
        let recent = (state.selection.map { [$0.path] } ?? []) + state.tabs.reversed().map(\.path)
            + state.history.entries.prefix(200).compactMap(\.requestFile)
        for p in recent where seen.insert(p).inserted {
            if let it = byPath[p] { out.append(SearchResult(item: it, score: 0, pathHits: [], via: nil)) }
            if out.count >= 15 { break }
        }
        return out
    }

    private func move(_ d: Int) {
        guard !rows.isEmpty else { return }
        cursor = (cursor + d + rows.count) % rows.count
    }

    private func openSelected() {
        guard rows.indices.contains(cursor) else { return }
        let url = rows[cursor].item.url
        close()
        state.selection = url
    }

    private func close() {
        searching?.cancel()
        state.showQuickOpen = false
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(Theme.rounded(10, .bold))
            Text(text).font(Theme.rounded(10.5))
        }
        .foregroundStyle(Theme.mutedInk)
    }
}

private struct ResultRow: View, Equatable {
    let result: SearchResult
    let selected: Bool

    static func == (a: ResultRow, b: ResultRow) -> Bool { a.selected == b.selected && a.result.id == b.result.id && a.result.pathHits == b.result.pathHits }

    var body: some View {
        let item = result.item
        HStack(spacing: 10) {
            Text(item.type == "graphql" ? "GQL" : item.method.uppercased() == "DELETE" ? "DEL" : item.method.uppercased())
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.method(item.type == "graphql" ? "gql" : item.method))
                .frame(width: 38, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Self.highlighted(item.path, from: item.fileNameOffset, to: item.path.count, hits: result.pathHits,
                                 base: Theme.ink, weight: .medium, size: 13)
                Self.highlighted(item.path, from: 0, to: max(0, item.fileNameOffset - 1), hits: result.pathHits,
                                 base: Theme.mutedInk, weight: .regular, size: 11.5)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 8)
            if let via = result.via {
                Text(via).font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk)
                    .padding(.horizontal, 6).frame(height: 17)
                    .background(Capsule().fill(Theme.track))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Theme.track : .clear))
        .padding(.horizontal, 6)
    }

    /// The fuzzy-matched characters in bold.
    private static func highlighted(_ chars: [Character], from: Int, to: Int, hits: Set<Int>,
                                    base: Color, weight: Font.Weight, size: CGFloat) -> Text {
        guard from < to else { return Text("") }
        var out = Text("")
        var run = ""
        var runHit = hits.contains(from)
        func flush() {
            guard !run.isEmpty else { return }
            out = out + Text(run)
                .font(Theme.rounded(size, runHit ? .heavy : weight))
                .foregroundColor(runHit ? Theme.ink : base)
            run = ""
        }
        for i in from..<to {
            let hit = hits.contains(i)
            if hit != runHit { flush(); runHit = hit }
            run.append(chars[i])
        }
        flush()
        return out
    }
}
