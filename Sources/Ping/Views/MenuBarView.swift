import AppKit
import SwiftUI

/// What opens when you click Ping in the menu bar.
struct MenuBarView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @ViewState private var mode = "requests"
    /// Tall enough for 6 results, short enough for a 13" screen.
    static let bodyHeight: CGFloat = 330

    var body: some View {
        VStack(spacing: 12) {
            header
            SegmentTabs(selection: $mode, options: [("requests", "Requests", 0), ("url", "URL", 0),
                                                    ("history", "History", state.history.entries.count)])
                .frame(maxWidth: .infinity, alignment: .leading)
            // Fixed-height body so the popover never grows past the screen.
            Group {
                switch mode {
                case "requests": MenuRequestSearch(open: { url in state.selection = url; showMain() })
                case "url": QuickPingCard()
                default:
                    VStack(spacing: 10) {
                        StatsStrip(entries: state.history.entries)
                        RecentList(open: open)
                    }
                }
            }
            .frame(height: Self.bodyHeight, alignment: .top)
            if mode != "history", let r = state.lastQuickResult {
                QuickResult(entry: r)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                    .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
            }
            footer
        }
        .padding(16)
        .frame(width: 380)
        // Solid, not the window's see-through material, so it stays readable over a white desktop.
        .background(Theme.canvas)
        .foregroundStyle(Theme.ink)
        .tint(Theme.flame)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: state.lastQuickResult?.id)
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Ping").font(Theme.rounded(15, .bold))
                Text(subtitle).font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk).lineLimit(1)
            }
            Spacer()
            if state.inFlightCount > 0 {
                ProgressView().controlSize(.small)
            }
            EnvironmentPicker(compact: true)
            QuitButton()
        }
    }

    private var subtitle: String {
        guard let c = state.activeCollection else { return "No collection open" }
        return c.name
    }

    private var footer: some View {
        HStack(spacing: 8) {
            PillButton(title: "Open Ping", symbol: Icons.open) { showMain() }
            PillButton(title: "All History", symbol: Icons.history, tint: Theme.mutedInk) { showHistory() }
            Spacer()
            if !state.history.entries.isEmpty {
                IconButton(symbol: Icons.delete, help: "Clear history", tint: Theme.danger) {
                    withAnimation(.snappy) { state.history.clear(); state.lastQuickResult = nil }
                }
            }
        }
    }

    private func showMain() { NSApp.activate(ignoringOtherApps: true); openWindow(id: "main") }
    private func showHistory() { NSApp.activate(ignoringOtherApps: true); openWindow(id: "history") }

    private func open(_ e: HistoryEntry) {
        if state.reveal(e) { showMain() } else { showHistory() }
    }
}

/// Fire a request at any URL, right from the menu bar.
private struct QuickPingCard: View {
    @Environment(AppState.self) private var state
    @ViewState private var url = ""
    @ViewState private var method = "GET"
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                Menu {
                    ForEach(["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"], id: \.self) { m in
                        Button(m) { method = m }
                    }
                } label: {
                    Text(method).font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.method(method))
                        .frame(width: 58, height: 34).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .pointer()
                Rectangle().fill(Theme.faint).frame(width: 1, height: 18)
                TextField("api.example.com/health", text: $url)
                    .textFieldStyle(.plain)
                    .font(Theme.mono(12))
                    .focused($focused)
                    .padding(.horizontal, 10)
                    .onSubmit(send)
                IconButton(symbol: Icons.send, help: "Send (↩)", size: 28, action: send)
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(url.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
                    .padding(.trailing, 3)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(focused ? Theme.fieldFocused : Theme.field))

        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: state.lastQuickResult?.id)
    }

    private func send() { state.quickPing(method: method, url: url) }
}

private struct QuickResult: View {
    @Environment(AppState.self) private var state
    let entry: HistoryEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(entry.error == nil ? "\(entry.status ?? 0)" : "ERR")
                .font(Theme.rounded(30, .bold))
                .foregroundStyle(Theme.status(entry.error == nil ? entry.status : nil))
                .contentTransition(.numericText())
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.error ?? HTTPRunner.reason(entry.status ?? 0))
                    .font(Theme.rounded(12.5, .semibold)).lineLimit(2)
                Text("\(Format.duration(entry.duration)) · \(Format.size(entry.size))")
                    .font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
            }
            Spacer()
            if let p = entry.responsePreview, !p.isEmpty {
                PillButton(title: "Copy", symbol: Icons.copy) { state.copy(JSONFormatter.pretty(p) ?? p) }
            }
        }
    }
}

/// Today's numbers: requests sent, success rate, median time.
private struct StatsStrip: View {
    let entries: [HistoryEntry]

    private var today: [HistoryEntry] { entries.filter { Calendar.current.isDateInToday($0.date) } }

    var body: some View {
        HStack(spacing: 8) {
            stat("\(today.count)", "today")
            stat(successRate, "success")
            stat(median, "median")
        }
    }

    private var successRate: String {
        guard !today.isEmpty else { return "—" }
        return "\(Int(Double(today.filter(\.isSuccess).count) / Double(today.count) * 100))%"
    }

    private var median: String {
        let d = today.filter { $0.error == nil }.map(\.duration).sorted()
        return d.isEmpty ? "—" : Format.duration(d[d.count / 2])
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(Theme.rounded(16, .bold)).monospacedDigit().contentTransition(.numericText())
            Text(label).font(Theme.rounded(10.5, .medium)).foregroundStyle(Theme.mutedInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .card(radius: 11)
    }
}

private struct RecentList: View {
    @Environment(AppState.self) private var state
    let open: (HistoryEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("RECENT").font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
                Spacer()
            }
            if state.history.entries.isEmpty {
                Text("Everything you send shows up here.")
                    .font(Theme.rounded(12)).foregroundStyle(Theme.mutedInk)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .card(radius: 10)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(state.history.entries.prefix(30)) { e in
                            HistoryRow(entry: e, open: { open(e) })
                                .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: .infinity)
                .animation(.snappy, value: state.history.entries.first?.id)
            }
        }
    }
}

/// One sent request: status dot, method, name/URL, and actions on hover.
struct HistoryRow: View {
    @Environment(AppState.self) private var state
    let entry: HistoryEntry
    var selected = false
    let open: () -> Void
    @ViewState private var hovering = false
    @ViewState private var flash: String?

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.status(entry.error == nil ? entry.status : nil)).frame(width: 7, height: 7)
            MethodBadge(method: entry.method, compact: true).frame(width: 30, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name == "Quick Ping" ? entry.shortURL : entry.name)
                    .font(Theme.rounded(12, .semibold)).lineLimit(1)
                Text(flash ?? subtitle)
                    .font(Theme.rounded(10.5))
                    .foregroundStyle(flash != nil ? AnyShapeStyle(Theme.success) : AnyShapeStyle(Theme.mutedInk))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if hovering {
                HStack(spacing: 0) {
                    mini(Icons.resend, "Send again") { state.resend(entry); show("Sent again") }
                    mini(Icons.curl, "Copy as cURL") { state.copy(entry.curl); show("cURL copied") }
                    mini(Icons.link, "Copy URL") { state.copy(entry.url); show("URL copied") }
                    if let p = entry.responsePreview, !p.isEmpty {
                        mini(Icons.copy, "Copy response") { state.copy(JSONFormatter.pretty(p) ?? p); show("Response copied") }
                    }
                }
                .transition(.opacity)
            } else {
                Text(entry.date, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                    .font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk.opacity(0.8))
            }
        }
        .padding(.leading, 10).padding(.trailing, 4)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(selected ? Theme.track : hovering ? Theme.cardStrong : Theme.card))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hovering = h } }
        .onTapGesture(count: 2, perform: open)
        .pointer()
        .help(entry.url)
    }

    private var subtitle: String {
        let status = entry.error ?? (entry.status.map(String.init) ?? "—")
        return "\(status) · \(Format.duration(entry.duration)) · \(entry.shortURL)"
    }

    private func show(_ text: String) {
        withAnimation(.snappy) { flash = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(.snappy) { flash = nil } }
    }

    private func mini(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        IconButton(symbol: symbol, help: help, size: 28, plain: true, action: action)
    }
}

/// Menu bar icon: the chosen mark (template), faded while sending, outlined after a failure.
struct MenuBarIcon: View {
    @Environment(AppState.self) private var state
    private let settings = MenuIconSettings.shared
    var body: some View {
        let failed = state.history.entries.first.map { !$0.isSuccess } ?? false
        Image(nsImage: MenuBarLogo.image(state.inFlightCount > 0 ? .sending : failed ? .failed : .idle, style: settings.style))
    }
}

/// A clear, properly sized Quit control for the menu bar popover.
private struct QuitButton: View {
    @ViewState private var hovering = false
    var body: some View {
        Button { NSApp.terminate(nil) } label: {
            HStack(spacing: 5) {
                Image(systemName: Icons.quit).font(.system(size: 12, weight: .semibold))
                Text("Quit").font(Theme.rounded(12, .medium))
            }
            .foregroundStyle(hovering ? Theme.ink : Theme.mutedInk)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(hovering ? Theme.fieldFocused : Theme.field))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointer()
        .onHover { hovering = $0 }
        .help("Quit Ping (⌘Q)")
    }
}

/// Search any request and send it straight from the menu bar.
private struct MenuRequestSearch: View {
    @Environment(AppState.self) private var state
    let open: (URL) -> Void
    @ViewState private var query = ""
    @ViewState private var items: [SearchItem] = []
    @ViewState private var rows: [SearchResult] = []
    @ViewState private var cursor = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.mutedInk)
                TextField("Search requests to send…", text: $query)
                    .textFieldStyle(.plain)
                    .font(Theme.rounded(13))
                    .focused($focused)
                    .onSubmit { sendSelected() }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        guard press.modifiers.contains(.command), rows.indices.contains(cursor) else { return .ignored }
                        open(rows[cursor].item.url); return .handled
                    }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.mutedInk.opacity(0.7)) }
                        .buttonStyle(.plain).pointer()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(focused ? Theme.fieldFocused : Theme.field))

            if rows.isEmpty {
                Text(query.isEmpty ? "Open a collection to send its requests from here" : "No matching requests")
                    .font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                if query.isEmpty {
                    Text("RECENT").font(Theme.rounded(9.5, .bold)).foregroundStyle(Theme.mutedInk)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4)
                }
                VStack(spacing: 2) {
                    ForEach(Array(rows.prefix(6).enumerated()), id: \.element.id) { i, r in
                        MenuRequestRow(result: r, selected: i == cursor,
                                       send: { cursor = i; sendSelected() }, open: { open(r.item.url) })
                            .onHover { inside in if inside, NSApp.currentEvent?.type == .mouseMoved { cursor = i } }
                    }
                }
                Text("↩ send  ·  ⌘↩ open in Ping").font(Theme.rounded(10)).foregroundStyle(Theme.mutedInk.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .onAppear {
            items = state.quickSearchIndex()
            refresh()
            focused = true
        }
        .onChange(of: query) { refresh() }
    }

    private func refresh() {
        cursor = 0
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            let byPath = Dictionary(items.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
            var seen = Set<String>()
            let recent = state.history.entries.prefix(200).compactMap(\.requestFile) + state.tabs.reversed().map(\.path)
            rows = recent.filter { seen.insert($0).inserted }.compactMap { byPath[$0] }.prefix(6)
                .map { SearchResult(item: $0, score: 0, pathHits: [], via: nil) }
        } else {
            rows = QuickSearch.search(q, in: items, limit: 6)
        }
    }

    private func move(_ d: Int) {
        let n = min(rows.count, 6)
        guard n > 0 else { return }
        cursor = (cursor + d + n) % n
    }

    private func sendSelected() {
        guard rows.indices.contains(cursor), let r = state.request(at: rows[cursor].item.url), let c = state.collection(for: r) else { return }
        state.send(r, in: c) { _ in
            if let e = state.history.entries.first, e.requestFile == r.fileURL.path { state.lastQuickResult = e }
        }
    }
}

private struct MenuRequestRow: View {
    @Environment(AppState.self) private var state
    let result: SearchResult
    let selected: Bool
    let send: () -> Void
    let open: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        let item = result.item
        let sending = state.request(at: item.url)?.isSending ?? false
        HStack(spacing: 8) {
            Text(item.type == "graphql" ? "GQL" : item.method.uppercased() == "DELETE" ? "DEL" : item.method.uppercased())
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.method(item.type == "graphql" ? "gql" : item.method))
                .frame(width: 36, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(String(item.name)).font(Theme.rounded(12.5, .medium)).lineLimit(1)
                Text(item.relPath).font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if sending {
                ProgressView().controlSize(.small).frame(width: 24)
            } else if hovering || selected {
                IconButton(symbol: Icons.curl, help: "Copy as cURL", size: 24) {
                    if let r = state.request(at: item.url) { state.copy(.curl, request: r) }
                }
                IconButton(symbol: Icons.open, help: "Open in Ping (⌘↩)", size: 24, action: open)
                IconButton(symbol: Icons.send, help: "Send (↩)", size: 24, action: send)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Theme.track : hovering ? Theme.card : .clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: send)
        .pointer()
        .onHover { hovering = $0 }
    }
}
