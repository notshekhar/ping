import AppKit
import SwiftUI
import WebKit

struct ResponseView: View {
    @Bindable var request: PingRequest
    @ViewState private var tab = "Body"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader {
                UnderlineTabs(selection: $tab, options: [
                    ("Body", request.stream != nil ? "Events" : "Response", request.stream?.events.count ?? 0),
                    ("Headers", "Headers", request.response?.headers.count ?? 0),
                    ("Tests", testsLabel, 0),
                    ("Console", "Console", (request.scriptReport?.logs.count ?? 0) + (request.scriptReport?.errors.count ?? 0)),
                ])
            } trailing: {
                if let s = request.stream, s.isOpen {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.success).frame(width: 7, height: 7)
                        Text("Streaming").foregroundStyle(Theme.success)
                        Text("· \(Format.size(s.bytes))").foregroundStyle(Theme.mutedInk)
                    }
                    .font(Theme.rounded(12, .medium)).monospacedDigit()
                } else if let r = request.response, !request.isSending {
                    StatusLine(response: r)
                    if r.error == nil, request.isSupported {
                        IconButton(symbol: "theatermasks", help: "Save as example (used by the mock server)", size: 24) {
                            let name = request.examples.isEmpty ? "Success" : "\(r.status) \(HTTPRunner.reason(r.status))"
                            withAnimation(.snappy) { request.examples.append(MockExample(response: r, name: name)) }
                        }
                    }
                }
            }
            .animation(.snappy, value: request.response?.status)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.canvas)
    }

    private var testsLabel: String {
        guard let r = request.scriptReport, !r.tests.isEmpty else { return "Tests" }
        return "Tests \(r.passed)/\(r.tests.count)"
    }

    @ViewBuilder private var content: some View {
        if let stream = request.stream, tab == "Body" {
            EventStreamView(stream: stream)
        } else if request.isSending && request.stream == nil {
            VStack(spacing: 12) {
                ProgressView().controlSize(.regular)
                Text("Waiting for response…").font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if tab == "Tests" {
            TestsResultView(report: request.scriptReport)
        } else if tab == "Console" {
            ConsoleView(report: request.scriptReport)
        } else if request.isSending {
            Color.clear
        } else if let r = request.response {
            if let err = r.error {
                EmptyState(symbol: "exclamationmark.octagon.fill", title: "Request failed", message: err)
            } else if tab == "Headers" {
                ResponseHeaders(headers: r.headers)
            } else if let doc = request.responseDoc {
                ResponseBody(response: r, doc: doc).id(r.body.hashValue ^ r.status)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            EmptyState(symbol: "bolt.fill", title: "Ready when you are", message: "Press ⌘↩ to send this request.")
        }
    }
}

/// `● 200 OK · 63 ms · 603 B`
private struct StatusLine: View {
    let response: HTTPResponse

    var body: some View {
        HStack(spacing: 6) {
            if let err = response.error {
                Circle().fill(Theme.varMissing).frame(width: 7, height: 7)
                Text(err == "Request cancelled" ? "Cancelled" : "Failed").foregroundStyle(Theme.varMissing)
            } else {
                Circle().fill(Theme.status(response.status)).frame(width: 7, height: 7)
                Text("\(response.status) \(response.statusText)").foregroundStyle(Theme.status(response.status))
                dot
                Text(Format.duration(response.duration))
                dot
                Text(Format.size(response.body.count))
            }
        }
        .font(Theme.rounded(12, .medium))
        .foregroundStyle(Theme.mutedInk)
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }

    private var dot: some View { Text("·").foregroundStyle(Theme.mutedInk.opacity(0.6)) }
}

// MARK: - Headers

private struct ResponseHeaders: View {
    let headers: [(String, String)]
    @ViewState private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, h in
                        HeaderRow(name: h.0, value: h.1) { copy("\(h.0): \(h.1)", "\(h.0) copied") }
                    }
                }
                .padding(.vertical, 6)
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            HStack(spacing: 8) {
                Text("\(headers.count) headers").font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
                if let copied { Text(copied).font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.success).transition(.opacity) }
                Spacer()
                PillButton(title: "Copy All", symbol: Icons.copy) {
                    copy(headers.map { "\($0.0): \($0.1)" }.joined(separator: "\n"), "All headers copied")
                }
                PillButton(title: "Copy as JSON", symbol: "curlybraces") {
                    let obj = "{\n" + headers.map { "  \(DataTree.quote($0.0)): \(DataTree.quote($0.1))" }.joined(separator: ",\n") + "\n}"
                    copy(obj, "Copied as JSON")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
        }
    }

    private func copy(_ s: String, _ msg: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        withAnimation(.snappy) { copied = msg }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(.snappy) { if copied == msg { copied = nil } } }
    }
}

private struct HeaderRow: View {
    let name: String
    let value: String
    let copy: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(name).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.mutedInk)
                .frame(width: 180, alignment: .leading)
                .textSelection(.enabled)
            Text(value).font(Theme.mono(12)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            IconButton(symbol: Icons.copy, help: "Copy header", size: 20, action: copy)
                .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 5)
        .background(hovering ? Theme.card : .clear)
        .onHover { hovering = $0 }
    }
}

// MARK: - Body

struct ResponseBody: View {
    enum Mode: String { case tree = "Tree", pretty = "Pretty", raw = "Raw", preview = "Preview" }

    let response: HTTPResponse
    let doc: ResponseDocument
    @ViewState private var mode: Mode?
    @ViewState private var copied = false

    private var modes: [Mode] {
        var m: [Mode] = []
        if doc.tree != nil { m.append(.tree) }
        if doc.format == .html { m.append(.preview) }
        m.append(.pretty)
        if doc.pretty != doc.raw { m.append(.raw) }
        return m
    }

    private var current: Mode { mode ?? modes.first ?? .pretty }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if doc.format == .image, let image = NSImage(data: response.body) {
                    ScrollView([.horizontal, .vertical]) { Image(nsImage: image).padding() }
                } else if doc.format == .binary {
                    EmptyState(symbol: "doc.zipper", title: "Binary response", message: "\(Format.size(response.body.count)) · save it to a file to inspect.")
                } else {
                    switch current {
                    case .tree:
                        if let tree = doc.tree { StructuredViewer(tree: tree) }
                    case .preview:
                        HTMLPreview(html: doc.raw, baseURL: URL(string: response.url))
                    case .pretty:
                        CodeEditor(text: .constant(doc.pretty), editable: false, language: SyntaxLanguage(doc.format))
                    case .raw:
                        CodeEditor(text: .constant(doc.raw), editable: false, language: SyntaxLanguage(doc.format))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            footer.padding(.horizontal, 16).frame(height: 40)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if modes.count > 1, doc.format != .image, doc.format != .binary {
                SegmentTabs(selection: Binding(get: { current }, set: { mode = $0 }),
                            options: modes.map { ($0, $0.rawValue, 0) })
                    .fixedSize()
            }
            Text(doc.format.label).font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.mutedInk)
            if let e = doc.parseError {
                Text(e).font(Theme.rounded(11)).foregroundStyle(Theme.warn).lineLimit(1)
            }
            Spacer(minLength: 4)
            PillButton(title: copied ? "Copied" : "Copy", symbol: copied ? "checkmark.circle.fill" : "doc.on.doc.fill") { copy() }
            PillButton(title: "Save", symbol: Icons.save) { save() }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(current == .raw ? doc.raw : doc.pretty, forType: .string)
        withAnimation(.snappy) { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(.snappy) { copied = false } }
    }

    private func save() {
        let panel = NSSavePanel()
        let ext = ["json": "json", "xml": "xml", "html": "html", "yaml": "yaml"][doc.format.rawValue]
        panel.nameFieldStringValue = "response" + (ext.map { "." + $0 } ?? "")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? response.body.write(to: url)
    }
}

/// Renders an HTML response. JavaScript is off; it's a preview, not a browser.
private struct HTMLPreview: NSViewRepresentable {
    let html: String
    let baseURL: URL?

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: .zero, configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        web.loadHTMLString(html, baseURL: baseURL)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {}
}

// MARK: - Tests & console

struct TestsResultView: View {
    let report: ScriptReport?

    var body: some View {
        if let report, !report.tests.isEmpty {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Chip(text: "\(report.passed) passed", symbol: "checkmark.circle.fill", tint: Theme.success)
                    if report.failed > 0 { Chip(text: "\(report.failed) failed", symbol: "xmark.circle.fill", tint: Theme.varMissing) }
                    Spacer()
                    Text("scripts took \(Format.duration(report.duration))").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                }
                .padding(.horizontal, 16).frame(height: 40)
                Rectangle().fill(Theme.hairline).frame(height: 1)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(report.tests.enumerated()), id: \.offset) { _, t in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: t.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(t.passed ? Theme.success : Theme.varMissing)
                                    .font(.system(size: 12)).padding(.top, 1)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(t.name).font(t.isAssertion ? Theme.mono(12) : Theme.rounded(12.5, .medium))
                                        if t.isAssertion {
                                            Text("assert").font(Theme.rounded(9.5, .bold)).foregroundStyle(Theme.mutedInk)
                                                .padding(.horizontal, 5).frame(height: 15)
                                                .background(Capsule().fill(Theme.track))
                                        }
                                    }
                                    if let e = t.error { Text(e).font(Theme.mono(11)).foregroundStyle(Theme.varMissing).textSelection(.enabled) }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                        }
                    }
                }
            }
        } else {
            EmptyState(symbol: "checklist", title: "No tests yet",
                       message: "Add assertions or a test script in the request's Tests tab, then send.")
        }
    }
}

struct ConsoleView: View {
    let report: ScriptReport?

    var body: some View {
        if let report, !report.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(report.errors.enumerated()), id: \.offset) { _, e in
                        line(icon: "exclamationmark.octagon.fill", tint: Theme.varMissing, phase: nil, text: e)
                    }
                    ForEach(Array(report.logs.enumerated()), id: \.offset) { _, l in
                        line(icon: l.level == "error" ? "xmark.circle.fill" : l.level == "warn" ? "exclamationmark.triangle.fill" : "chevron.right",
                             tint: l.level == "error" ? Theme.varMissing : l.level == "warn" ? Theme.warn : Theme.mutedInk,
                             phase: l.phase, text: l.text)
                    }
                    ForEach(Array(report.changed.enumerated()), id: \.offset) { _, c in
                        line(icon: "arrow.right.circle.fill", tint: Theme.varOK, phase: "set", text: c)
                    }
                }
                .padding(.vertical, 6)
            }
        } else {
            EmptyState(symbol: Icons.terminal, title: "Console is empty",
                       message: "console.log output, script errors and variables set by scripts show up here.")
        }
    }

    private func line(icon: String, tint: Color, phase: String?, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint).frame(width: 14).padding(.top, 2)
            if let phase { Text(phase).font(Theme.mono(10.5)).foregroundStyle(Theme.mutedInk).frame(width: 92, alignment: .leading) }
            Text(text).font(Theme.mono(11.5)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 5)
    }
}


// MARK: - Server-Sent Events

/// Live list of SSE events, newest at the bottom, with the selected event's data below.
struct EventStreamView: View {
    @Bindable var stream: EventStream
    @ViewState private var selected: UUID?
    @ViewState private var filter = ""
    @ViewState private var follow = true

    private var shown: [SSEEvent] {
        filter.isEmpty ? stream.events : stream.events.filter {
            $0.event.localizedCaseInsensitiveContains(filter) || $0.data.localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SearchField(text: $filter, prompt: "Filter events").frame(maxWidth: 240)
                Spacer()
                Text(summary).font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk).monospacedDigit()
                HStack(spacing: 6) {
                    CheckBox(isOn: $follow)
                    Text("Follow").font(Theme.rounded(12))
                }
                .help("Keep the newest event in view")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            VSplitView {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(shown) { e in
                                EventRow(event: e, selected: selected == e.id)
                                    .id(e.id)
                                    .onTapGesture { selected = e.id; follow = false }
                                    .pointer()
                            }
                        }
                        .padding(.horizontal, 6).padding(.bottom, 6)
                    }
                    .onChange(of: stream.events.count) {
                        if follow, let last = shown.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .frame(minHeight: 120, idealHeight: 260)
                detail.frame(minHeight: 100)
            }
            .overlay {
                if stream.events.isEmpty {
                    EmptyState(symbol: "dot.radiowaves.right", title: stream.isOpen ? "Connected — waiting for events…" : "No events",
                               message: stream.isOpen ? "Press Send again (or ⌘↩) to stop listening." : nil)
                }
            }
        }
    }

    private var summary: String {
        let n = stream.events.count
        let span = (stream.closedAt ?? Date()).timeIntervalSince(stream.openedAt)
        return "\(n) event\(n == 1 ? "" : "s") · \(Format.duration(span))" + (stream.isOpen ? "" : " · closed")
    }

    @ViewBuilder private var detail: some View {
        if let e = stream.events.first(where: { $0.id == selected }) ?? (follow ? shown.last : nil) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("#\(e.index)").font(Theme.mono(11.5, .semibold))
                    Chip(text: e.event)
                    if let id = e.lastEventID { Text("id \(id)").font(Theme.mono(11)).foregroundStyle(Theme.mutedInk) }
                    Spacer()
                    IconButton(symbol: Icons.copy, help: "Copy data", size: 22, plain: true) {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(e.data, forType: .string)
                    }
                }
                .padding(.horizontal, 14).frame(height: 34)
                .overlay(alignment: .top) { Rectangle().fill(Theme.faint).frame(height: 1) }
                let pretty = JSONFormatter.pretty(e.data)
                CodeCard(text: .constant(pretty ?? e.data), editable: false, language: pretty == nil ? .plain : .json)
                    .id(e.id)
            }
        } else {
            Color.clear
        }
    }
}

private struct EventRow: View {
    let event: SSEEvent
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("#\(event.index)").font(Theme.mono(11)).foregroundStyle(Theme.mutedInk).frame(width: 40, alignment: .trailing)
            Text(String(format: "+%.2fs", event.offset)).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk).frame(width: 62, alignment: .leading)
            Text(event.event).font(Theme.mono(11.5, .semibold))
                .foregroundStyle(event.event == "message" ? Theme.mutedInk : Theme.info)
                .lineLimit(1).frame(width: 90, alignment: .leading)
            Text(event.data.replacingOccurrences(of: "\n", with: " ")).font(Theme.mono(11.5)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Theme.cardStrong : .clear))
        .contentShape(Rectangle())
    }
}
