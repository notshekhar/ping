import AppKit
import SwiftUI

/// Every request ever sent, by day, with full request / response / cURL detail.
struct HistoryWindow: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @ViewState private var search = ""
    @ViewState private var selected: UUID?

    private var filtered: [HistoryEntry] {
        guard !search.isEmpty else { return state.history.entries }
        return state.history.entries.filter {
            $0.url.localizedCaseInsensitiveContains(search) || $0.name.localizedCaseInsensitiveContains(search)
                || $0.method.localizedCaseInsensitiveContains(search) || String($0.status ?? 0).hasPrefix(search)
        }
    }

    private var days: [(Date, [HistoryEntry])] {
        let groups = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header.padding(.horizontal, 16).padding(.top, 40).padding(.bottom, 12).background(TitleBarArea())
                SearchField(text: $search, prompt: "Filter by URL, name, method or status")
                    .padding(.horizontal, 16).padding(.bottom, 12)
                Rectangle().fill(Theme.hairline).frame(height: 1)
                if days.isEmpty {
                    EmptyState(symbol: Icons.history, title: search.isEmpty ? "Nothing sent yet" : "No matches",
                               message: search.isEmpty ? "Requests you send show up here, by day." : nil)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(days, id: \.0) { day, entries in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(dayTitle(day)).font(Theme.rounded(13, .bold))
                                        Spacer()
                                        Text("\(entries.count)").font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.mutedInk)
                                    }
                                    .padding(.horizontal, 4).padding(.bottom, 2)
                                    ForEach(entries) { e in
                                        HistoryRow(entry: e, selected: selected == e.id, open: { open(e) })
                                            .onTapGesture { withAnimation(.snappy(duration: 0.15)) { selected = e.id } }
                                            .pointer()
                                            .contextMenu {
                                                Button("Send Again") { state.resend(e) }
                                                Button("Copy as cURL") { state.copy(e.curl) }
                                                if e.requestFile != nil { Button("Open Request") { open(e) } }
                                                Divider()
                                                Button("Delete", role: .destructive) { withAnimation(.snappy) { state.history.remove([e.id]) } }
                                            }
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                    .scrollIndicators(.never)
                }
            }
            .frame(width: 400)
            .background(Theme.sidebar)
            Rectangle().fill(Theme.hairline).frame(width: 1)
            Group {
                if let e = state.history.entries.first(where: { $0.id == selected }) {
                    HistoryDetail(entry: e, open: { open(e) })
                } else {
                    EmptyState(symbol: "cursorarrow.click.2", title: "Select a request", message: "Its request, response and cURL show up here.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 900, minHeight: 520)
    }

    private var header: some View {
        HStack(spacing: 12) {
            PingGlyph(size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("History").font(Theme.rounded(18, .bold))
                Text("\(state.history.entries.count) requests").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
            }
            Spacer()
            if !state.history.entries.isEmpty {
                PillButton(title: "Clear", symbol: Icons.delete, tint: Theme.danger) {
                    withAnimation(.snappy) { state.history.clear(); selected = nil }
                }
            }
        }
    }

    private func dayTitle(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    private func open(_ e: HistoryEntry) {
        if state.reveal(e) { NSApp.activate(ignoringOtherApps: true); openWindow(id: "main") }
    }
}

struct HistoryDetail: View {
    @Environment(AppState.self) private var state
    let entry: HistoryEntry
    let open: () -> Void
    @ViewState private var tab = "Response"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        MethodBadge(method: entry.method)
                        Text(entry.name).font(Theme.rounded(17, .bold)).lineLimit(1)
                    }
                    Text(entry.url).font(Theme.mono(11.5)).foregroundStyle(Theme.mutedInk).textSelection(.enabled).lineLimit(2)
                }
                Spacer()
                if entry.requestFile != nil { PillButton(title: "Open", symbol: Icons.open, tint: Theme.mutedInk, action: open) }
                PrimaryButton(title: "Send Again", height: 28) { state.resend(entry) }
            }
            HStack(spacing: 6) {
                if let err = entry.error { Chip(text: err, symbol: "xmark.circle.fill", tint: Theme.danger) }
                else { Chip(text: "\(entry.status ?? 0)", tint: Theme.status(entry.status)) }
                Chip(text: Format.duration(entry.duration), symbol: Icons.history)
                Chip(text: Format.size(entry.size), symbol: "arrow.down")
                if let env = entry.environment { Chip(text: env, symbol: Icons.environment) }
                Spacer()
                Text(entry.date.formatted(date: .abbreviated, time: .standard)).font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
            }
            HStack {
                SegmentTabs(selection: $tab, options: [("Response", "Response", 0), ("Request", "Request", 0), ("cURL", "cURL", 0)])
                Spacer()
                PillButton(title: "Copy", symbol: Icons.copy) { state.copy(text) }
            }
            CodeCard(text: .constant(text), editable: false)
        }
        .padding(.horizontal, 20)
        .padding(.top, 40)
        .padding(.bottom, 20)
    }

    private var text: String {
        switch tab {
        case "Request":
            let headers = entry.headers.map { "\($0[0]): \($0[1])" }.joined(separator: "\n")
            return "\(entry.method) \(entry.url)\n\(headers)" + (entry.body.map { "\n\n" + (JSONFormatter.pretty($0) ?? $0) } ?? "")
        case "cURL":
            return entry.curl
        default:
            guard let p = entry.responsePreview else { return entry.error ?? "" }
            return JSONFormatter.pretty(p) ?? p
        }
    }
}
