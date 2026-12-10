import AppKit
import SwiftUI

// MARK: - Window

/// The Mock Server window: start/stop, settings, routes and a live request log.
struct MockWindow: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let c = state.mockTarget ?? state.activeCollection {
            MockContent(server: state.mock(for: c))
        } else {
            EmptyState(symbol: "server.rack", title: "No collection open",
                       message: "Open a collection, then right-click it and choose Mock Server…")
                .frame(minWidth: 700, minHeight: 420)
        }
    }
}

private struct MockContent: View {
    @Environment(AppState.self) private var state
    @Bindable var server: MockServer
    @ViewState private var routeFilter = ""
    @ViewState private var selected: UUID?
    @ViewState private var portText = ""

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header.padding(.horizontal, 16).padding(.top, 36).padding(.bottom, 12).background(TitleBarArea())
                settings.padding(.horizontal, 16).padding(.bottom, 12)
                Rectangle().fill(Theme.faint).frame(height: 1)
                routes
            }
            .frame(width: 430)
            .background(Theme.sidebar)
            Rectangle().fill(Theme.faint).frame(width: 1)
            VSplitView {
                logList.frame(minHeight: 160, idealHeight: 280)
                logDetail.frame(minHeight: 160)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 980, minHeight: 600)
        .foregroundStyle(Theme.ink)
        .onAppear { portText = String(server.port) }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "server.rack").font(.system(size: 17)).foregroundStyle(Theme.mutedInk)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Mock Server").font(Theme.rounded(15, .semibold))
                    Text(server.collection.name).font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                }
                Spacer()
                if server.isRunning {
                    Button { server.stop() } label: {
                        Label("Stop", systemImage: "stop.fill").font(Theme.rounded(12.5, .semibold))
                            .padding(.horizontal, 14).frame(height: 30)
                            .background(Capsule().fill(Theme.fieldFocused))
                    }
                    .buttonStyle(.plain).pointer()
                } else {
                    Button { applyPort(); server.start() } label: {
                        Label("Start", systemImage: "play.fill").font(Theme.rounded(12.5, .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16).frame(height: 30)
                            .background(Capsule().fill(Theme.flame))
                    }
                    .buttonStyle(.plain).pointer()
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
            HStack(spacing: 8) {
                Circle().fill(server.isRunning ? Theme.success : Theme.mutedInk.opacity(0.4)).frame(width: 7, height: 7)
                if server.isRunning {
                    Text(server.baseURL).font(Theme.mono(12.5, .medium)).textSelection(.enabled)
                    IconButton(symbol: Icons.copy, help: "Copy address", size: 22, plain: true) { state.copy(server.baseURL) }
                    Spacer()
                    Text("HTTP · SSE · WS · UDP").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                    Text("\(server.hits) hit\(server.hits == 1 ? "" : "s")").font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
                } else if let err = server.startError {
                    Text(err).font(Theme.rounded(12)).foregroundStyle(Theme.danger).lineLimit(2)
                } else {
                    Text("Stopped").font(Theme.rounded(12)).foregroundStyle(Theme.mutedInk)
                }
            }
            .frame(height: 22)
        }
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 14) {
                labeled("Port") {
                    TextField("4010", text: $portText).textFieldStyle(.plain).font(Theme.mono(12.5)).frame(width: 52)
                        .onSubmit { applyPort(restart: true) }
                }
                labeled("Delay") {
                    TextField("0", value: $server.delayMs, format: .number).textFieldStyle(.plain).font(Theme.mono(12.5)).frame(width: 44)
                    Text("ms").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                }
                Spacer()
            }
            toggle("Send Ping's requests to the mock", $server.routeApp,
                   help: "Requests you send from this collection go to the mock instead of the real API")
            toggle("Allow CORS (for browser apps)", $server.cors)
            toggle("Share on local network (test from your phone)", $server.lan, restart: true)
            toggle("Forward unmatched requests to the real API", $server.proxyUnmatched)
            if server.proxyUnmatched {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 10)).foregroundStyle(Theme.mutedInk)
                    VarField(text: $server.proxyTarget, placeholder: "{{baseUrl}} or https://api.example.com", fontSize: 12)
                        .frame(height: 22)
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.field))
                .environment(\.varContext, proxyVarContext)
            }
        }
        .font(Theme.rounded(12))
    }

    private var proxyVarContext: VarContext {
        let c = server.collection
        let scratch = PingRequest(fileURL: c.root.appendingPathComponent(".ping-mock.yml"), text: "")
        return VarContext(version: c.selectedEnvironmentName.hashValue, environmentName: c.selectedEnvironmentName,
                          resolve: { VariableResolver(request: scratch, collection: c).resolve($0) },
                          set: { _, _ in }, names: { [] })
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
            HStack(spacing: 3) { content() }
                .padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.field))
        }
    }

    private func toggle(_ title: String, _ value: Binding<Bool>, help: String? = nil, restart: Bool = false) -> some View {
        HStack(spacing: 8) {
            CheckBox(isOn: Binding(get: { value.wrappedValue }, set: { v in
                value.wrappedValue = v
                if restart, server.isRunning { server.start() }
            }))
            Text(title).foregroundStyle(Theme.ink.opacity(0.9))
            Spacer()
        }
        .help(help ?? title)
    }

    private func applyPort(restart: Bool = false) {
        if let p = Int(portText.trimmingCharacters(in: .whitespaces)), (1...65535).contains(p), p != server.port {
            server.port = p
            if restart, server.isRunning { server.start() }
        }
        portText = String(server.port)
    }

    // MARK: Routes

    private var routes: some View {
        let all = server.routes()
        let shown = routeFilter.isEmpty ? all : all.filter {
            "\($0.method) \($0.display) \($0.request.name)".localizedCaseInsensitiveContains(routeFilter)
        }
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("ROUTES").font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
                Text("\(all.count)").font(Theme.rounded(10.5, .medium)).foregroundStyle(Theme.mutedInk.opacity(0.8))
                Spacer()
                SearchField(text: $routeFilter, prompt: "Filter routes").frame(width: 170)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(shown, id: \.request.fileURL) { r in
                        RouteRow(route: r, server: server)
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
            }
        }
    }

    // MARK: Log

    private var logList: some View {
        VStack(spacing: 0) {
            if !server.clients.isEmpty { ClientsPanel(server: server) }
            PaneHeader {
                Text("Requests").font(Theme.rounded(12.5, .semibold))
            } trailing: {
                if !server.log.isEmpty {
                    TextAction(title: "Clear") { server.log.removeAll(); selected = nil }
                }
            }
            if server.log.isEmpty {
                EmptyState(symbol: "dot.radiowaves.left.and.right", title: server.isRunning ? "Listening…" : "Start the server",
                           message: server.isRunning
                               ? "Call \(server.baseURL)/… from your app, a browser or curl. Requests show up here live."
                               : "Every request in this collection becomes a route that answers with its examples.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(server.log) { e in
                            LogRow(entry: e, selected: selected == e.id)
                                .onTapGesture { selected = e.id }
                                .pointer()
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    @ViewBuilder private var logDetail: some View {
        if let e = server.log.first(where: { $0.id == selected }) ?? (selected == nil ? server.log.first : nil) {
            LogDetail(entry: e)
        } else {
            Color.clear
        }
    }
}

private struct RouteRow: View {
    @Environment(AppState.self) private var state
    let route: MockServer.Route
    let server: MockServer
    @ViewState private var hovering = false

    var body: some View {
        let examples = route.request.examples.count
        let isWS = route.method == "WS"
        let replies = route.request.socketMock.replies.count
        let recorded = !isWS && examples == 0 && server.recorded(route.request.fileURL) != nil
        HStack(spacing: 8) {
            MethodBadge(method: route.method, compact: true).frame(width: 46, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(route.display).font(Theme.mono(11.5)).lineLimit(1).truncationMode(.middle)
                Text(route.request.name).font(Theme.rounded(10.5)).foregroundStyle(Theme.mutedInk).lineLimit(1)
            }
            Spacer(minLength: 4)
            if isWS {
                Chip(text: replies > 0 ? "\(replies) repl\(replies == 1 ? "y" : "ies")" : (route.request.socketMock.echo ? "echo" : "silent"),
                     tint: replies > 0 ? Theme.success : Theme.info)
            } else if examples > 0 {
                Chip(text: "\(examples) example\(examples == 1 ? "" : "s")", tint: Theme.success)
            } else if recorded {
                Chip(text: "last response", tint: Theme.info)
            } else {
                Chip(text: "no example")
            }
            if hovering {
                IconButton(symbol: Icons.copy, help: "Copy mock URL", size: 22, plain: true) {
                    let u = server.mockURL(for: route.request)
                    state.copy(isWS ? u.replacingOccurrences(of: "http://", with: "ws://") : u)
                }
            }
        }
        .padding(.horizontal, 8).frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.card : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { state.selection = route.request.fileURL }
        .pointer()
        .help("Open “\(route.request.name)”")
    }
}

private struct LogRow: View {
    let entry: MockServer.LogEntry
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(entry.date.formatted(date: .omitted, time: .standard)).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk)
            MethodBadge(method: entry.method, compact: true).frame(width: 46, alignment: .leading)
            Text(entry.path + (entry.query.isEmpty ? "" : "?" + entry.query)).font(Theme.mono(12)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            Text(sourceLabel).font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk).lineLimit(1)
            Text("\(entry.status)").font(Theme.mono(12, .semibold)).foregroundStyle(Theme.status(entry.status)).frame(width: 34, alignment: .trailing)
            Text(Format.duration(entry.duration)).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk).frame(width: 58, alignment: .trailing)
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Theme.cardStrong : .clear))
        .contentShape(Rectangle())
    }

    private var sourceLabel: String {
        switch entry.source {
        case .example: return entry.example ?? "example"
        case .recorded: return "last response"
        case .proxy: return "→ " + (entry.example ?? "proxy")
        case .notFound: return "no route"
        case .noExample: return "no example"
        case .preflight: return "CORS preflight"
        case .error: return "error"
        }
    }
}

private struct LogDetail: View {
    @Environment(AppState.self) private var state
    let entry: MockServer.LogEntry
    @ViewState private var tab = "Response"

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader {
                UnderlineTabs(selection: $tab, options: [("Response", "Response", 0), ("Request", "Request", 0)])
            } trailing: {
                if let route = entry.route { Text(route).font(Theme.mono(11)).foregroundStyle(Theme.mutedInk).lineLimit(1) }
                if let f = entry.requestFile {
                    TextAction(title: "Open Request") { state.selection = f }
                }
            }
            let headers = tab == "Response" ? entry.responseHeaders : entry.requestHeaders
            let body = tab == "Response" ? entry.responseBody : entry.requestBody
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(headers.enumerated()), id: \.offset) { _, h in
                            HStack(alignment: .top, spacing: 8) {
                                Text(h.0).font(Theme.mono(11.5, .semibold)).foregroundStyle(Theme.mutedInk)
                                Text(h.1).font(Theme.mono(11.5)).textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 10)
                }
                .frame(maxHeight: 130)
                Rectangle().fill(Theme.faint).frame(height: 1)
                CodeCard(text: .constant(pretty(body)), editable: false, language: language(headers))
                    .id("\(entry.id)-\(tab)")
            }
        }
    }

    private func pretty(_ s: String) -> String { JSONFormatter.pretty(s) ?? s }

    private func language(_ headers: [(String, String)]) -> SyntaxLanguage {
        let ct = headers.first { $0.0.lowercased() == "content-type" }?.1.lowercased() ?? ""
        if ct.contains("json") { return .json }
        if ct.contains("xml") || ct.contains("html") { return .xml }
        return JSONFormatter.pretty(tab == "Response" ? entry.responseBody : entry.requestBody) != nil ? .json : .plain
    }
}

// MARK: - Mock tab (request editor)

/// The request's examples: the responses its mock route answers with.
struct ExamplesEditor: View {
    @Environment(AppState.self) private var state
    @Bindable var request: PingRequest
    @ViewState private var selected: UUID?
    @ViewState private var section = "Body"

    private var collection: PingCollection? { state.collection(for: request) }
    private var index: Int? {
        request.examples.firstIndex { $0.id == selected } ?? (request.examples.isEmpty ? nil : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            exampleBar
            if let i = index {
                editor($request.examples[i])
            } else {
                EmptyState(symbol: "theatermasks.fill", title: "No examples yet",
                           message: "Examples are the responses this request's mock route answers with. "
                               + "Add one, or send the request and click Save as Example on the response.")
            }
        }
    }

    private var exampleBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(request.examples) { ex in
                        let on = ex.id == (index.map { request.examples[$0].id })
                        Button { selected = ex.id } label: {
                            HStack(spacing: 5) {
                                Circle().fill(Theme.status(ex.status)).frame(width: 6, height: 6)
                                Text(ex.name).font(Theme.rounded(12, on ? .semibold : .regular)).lineLimit(1)
                                if ex.isDefault { Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(Theme.mutedInk) }
                            }
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(Capsule().fill(on ? Theme.fieldFocused : .clear))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain).pointer()
                        .contextMenu {
                            Button("Duplicate") { duplicate(ex) }
                            Button("Make Default") { makeDefault(ex) }
                            Divider()
                            Button("Delete", role: .destructive) { delete(ex) }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            Spacer(minLength: 4)
            if request.response?.error == nil, request.response != nil {
                IconButton(symbol: "square.and.arrow.down.on.square", help: "Save the current response as an example") { saveResponse() }
            }
            IconButton(symbol: Icons.add, help: "Add example") { add() }
            if let c = collection, let m = state.runningMock(for: c) {
                IconButton(symbol: Icons.link, help: "Copy mock URL · \(m.mockURL(for: request))") { state.copy(m.mockURL(for: request)) }
            }
        }
        .padding(.horizontal, 12).frame(height: 40)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.faint).frame(height: 1) }
    }

    private func editor(_ ex: Binding<MockExample>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("Name", text: ex.name).textFieldStyle(.plain).font(Theme.rounded(13, .semibold)).frame(minWidth: 80)
                field("Status") {
                    TextField("200", value: ex.status, format: .number.grouping(.never)).textFieldStyle(.plain)
                        .font(Theme.mono(12.5, .semibold)).foregroundStyle(Theme.status(ex.wrappedValue.status)).frame(width: 34)
                    Text(HTTPRunner.reason(ex.wrappedValue.status)).font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk).lineLimit(1)
                }
                field("Delay") {
                    TextField("0", value: ex.delayMs, format: .number.grouping(.never)).textFieldStyle(.plain).font(Theme.mono(12.5)).frame(width: 40)
                    Text("ms").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                }
                Menu {
                    ForEach(["json", "text", "xml", "html"], id: \.self) { t in Button(t.uppercased()) { ex.wrappedValue.bodyType = t } }
                    Divider()
                    Button("SSE (event stream)") {
                        ex.wrappedValue.bodyType = "sse"
                        if ex.wrappedValue.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || ex.wrappedValue.body.trimmingCharacters(in: .whitespacesAndNewlines) == "{\n  \n}" {
                            ex.wrappedValue.body = Self.sseSample
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(ex.wrappedValue.bodyType.uppercased()).font(Theme.rounded(11.5, .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Theme.mutedInk)
                    }
                    .padding(.horizontal, 9).frame(height: 26)
                    .background(Capsule().fill(Theme.field))
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().pointer()
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            if ex.wrappedValue.bodyType == "sse" {
                HStack(spacing: 10) {
                    field("Every") {
                        TextField("1000", value: ex.intervalMs, format: .number.grouping(.never)).textFieldStyle(.plain).font(Theme.mono(12.5)).frame(width: 48)
                        Text("ms").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                    }
                    HStack(spacing: 6) {
                        CheckBox(isOn: ex.loop)
                        Text("Loop forever").font(Theme.rounded(12))
                    }
                    Spacer()
                    Text("\(MockExample.eventBlocks(ex.wrappedValue.body).count) events · blank line between events")
                        .font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
            }

            PaneHeader {
                UnderlineTabs(selection: $section, options: [
                    ("Body", "Body", 0),
                    ("Headers", "Headers", ex.wrappedValue.headers.filter(\.enabled).count),
                    ("When", "Match When", ex.wrappedValue.rules.filter(\.enabled).count),
                ])
            } trailing: {
                if section == "Body" {
                    Menu {
                        ForEach(Fake.names, id: \.self) { n in Button("{{$\(n)}}") { ex.wrappedValue.body += "{{$\(n)}}" } }
                        Divider()
                        Button("{{request.params.id}}") { ex.wrappedValue.body += "{{request.params.id}}" }
                        Button("{{request.query.page}}") { ex.wrappedValue.body += "{{request.query.page}}" }
                        Button("{{request.body.name}}") { ex.wrappedValue.body += "{{request.body.name}}" }
                        Button("{{request.headers.authorization}}") { ex.wrappedValue.body += "{{request.headers.authorization}}" }
                    } label: {
                        Label("Insert", systemImage: "wand.and.stars").font(Theme.rounded(11.5, .medium)).foregroundStyle(Theme.mutedInk)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().pointer()
                    .help("Dynamic values: fake data and parts of the incoming request")
                }
            }

            switch section {
            case "Headers":
                KVTable(rows: ex.headers, addTitle: "Add Header")
            case "When":
                RulesEditor(rules: ex.rules, isDefault: ex.isDefault)
            default:
                CodeCard(text: ex.body, placeholder: "{\n  \"id\": \"{{request.params.id}}\",\n  \"email\": \"{{$randomEmail}}\"\n}",
                         language: ["json"].contains(ex.wrappedValue.bodyType) ? .json : ["text", "sse"].contains(ex.wrappedValue.bodyType) ? .plain : .xml)
                    .id(ex.wrappedValue.id)
            }
        }
    }

    static let sseSample = """
    event: status
    data: {"state": "started", "at": "{{$isoTimestamp}}"}

    data: {"token": "Hello"}

    data: {"token": " from"}

    data: {"token": " Ping"}

    event: done
    data: {"id": "{{$uuid}}"}
    """

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 5) {
            Text(label).font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
            HStack(spacing: 4) { content() }
        }
        .padding(.horizontal, 9).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.field))
    }

    private func add() {
        let ex = MockExample(name: request.examples.isEmpty ? "Success" : "Example \(request.examples.count + 1)",
                             body: request.examples.isEmpty ? "{\n  \n}" : "")
        withAnimation(.snappy) { request.examples.append(ex) }
        selected = ex.id
    }

    private func saveResponse() {
        guard let r = request.response else { return }
        let name = r.status < 300 ? (request.examples.contains { $0.name == "Success" } ? "\(r.status) \(HTTPRunner.reason(r.status))" : "Success")
                                  : "\(r.status) \(HTTPRunner.reason(r.status))"
        let ex = MockExample(response: r, name: name)
        withAnimation(.snappy) { request.examples.append(ex) }
        selected = ex.id
    }

    private func duplicate(_ ex: MockExample) {
        var copy = ex
        copy.id = UUID(); copy.name += " copy"; copy.isDefault = false; copy.node = nil
        request.examples.append(copy)
        selected = copy.id
    }

    private func makeDefault(_ ex: MockExample) {
        for i in request.examples.indices { request.examples[i].isDefault = request.examples[i].id == ex.id }
    }

    private func delete(_ ex: MockExample) {
        withAnimation(.snappy) { request.examples.removeAll { $0.id == ex.id } }
        if selected == ex.id { selected = nil }
    }
}

private struct RulesEditor: View {
    @Binding var rules: [MockRule]
    @Binding var isDefault: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    CheckBox(isOn: $isDefault)
                    Text("Default example").font(Theme.rounded(12.5))
                    Text("· answers when no other example's rules match").font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
                }
                .padding(.horizontal, 16).frame(height: 38)
                ForEach($rules) { $rule in
                    HStack(spacing: 8) {
                        CheckBox(isOn: $rule.enabled)
                        Menu {
                            ForEach(MockRule.Source.allCases, id: \.self) { s in Button(s.rawValue) { rule.source = s } }
                        } label: {
                            HStack(spacing: 4) {
                                Text(rule.source.rawValue).font(Theme.mono(11.5, .semibold))
                                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Theme.mutedInk)
                            }
                            .padding(.horizontal, 8).frame(width: 74, height: 24, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.track))
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().pointer()
                        TextField(rule.placeholder, text: $rule.name).textFieldStyle(.plain).font(Theme.mono(12))
                        Text("=").font(Theme.mono(12)).foregroundStyle(Theme.mutedInk)
                        TextField("value · * any · ! missing · /regex/", text: $rule.value).textFieldStyle(.plain).font(Theme.mono(12))
                        IconButton(symbol: Icons.delete, help: "Remove rule", size: 22, plain: true) {
                            withAnimation(.snappy) { rules.removeAll { $0.id == rule.id } }
                        }
                    }
                    .opacity(rule.enabled ? 1 : 0.55)
                    .padding(.horizontal, 16).frame(height: 34)
                }
                Button { withAnimation(.snappy) { rules.append(MockRule()) } } label: {
                    Label("Add Rule", systemImage: Icons.add).font(Theme.rounded(12, .medium)).foregroundStyle(Theme.mutedInk)
                }
                .buttonStyle(.plain).pointer().padding(.horizontal, 16).padding(.vertical, 8)
                Text("This example answers only when every rule matches; the one with the most matching rules wins. "
                     + "Tip: pick any example by sending an x-ping-example: <name> header.")
                    .font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
                    .padding(.horizontal, 16).padding(.top, 4)
            }
        }
    }
}

// MARK: - Entry points

/// "● Mock :4010" in the status bar while the active collection's mock runs.
struct MockPill: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    @ViewState private var hovering = false

    var body: some View {
        if let c = state.activeCollection, let m = state.runningMock(for: c) {
            Button {
                state.mockTarget = c
                openWindow(id: "mock")
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(Theme.success).frame(width: 7, height: 7)
                    Text("Mock :\(String(m.port))").font(Theme.rounded(12, .semibold))
                    if m.routeApp { Image(systemName: "arrow.triangle.turn.up.right.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.mutedInk) }
                }
                .padding(.horizontal, 10).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.fieldFocused : Theme.field))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain).pointer()
            .onHover { hovering = $0 }
            .help(m.routeApp ? "Mock server running · Ping's requests go to it" : "Mock server running at \(m.baseURL)")
        }
    }
}

/// Sidebar menu items for a collection's mock server.
struct MockMenuItems: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow
    let collection: PingCollection

    var body: some View {
        let m = state.mocks[collection.root.path]
        Button("Mock Server…") {
            state.mockTarget = collection
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "mock")
        }
        if m?.isRunning == true {
            Button("Stop Mock Server") { m?.stop() }
        } else {
            Button("Start Mock Server") { state.mock(for: collection).start() }
        }
    }
}


/// Connected WebSocket clients, with a box to push a message to them from Ping.
private struct ClientsPanel: View {
    @Bindable var server: MockServer
    @ViewState private var text = "{\"type\": \"notice\", \"text\": \"hello from Ping\"}"
    @ViewState private var target: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(Theme.success).frame(width: 7, height: 7)
                Text("\(server.clients.count) WebSocket client\(server.clients.count == 1 ? "" : "s") connected").font(Theme.rounded(12.5, .semibold))
                Spacer()
                Menu {
                    Button("All clients") { target = nil }
                    Divider()
                    ForEach(server.clients) { c in
                        Button("\(c.path) · \(c.connectedAt.formatted(date: .omitted, time: .standard))") { target = c.id }
                    }
                } label: {
                    Text(target.flatMap { id in server.clients.first { $0.id == id }?.path } ?? "All clients")
                        .font(Theme.rounded(11.5, .medium)).foregroundStyle(Theme.mutedInk)
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize().pointer()
            }
            HStack(spacing: 8) {
                TextField("Message to push", text: $text, axis: .vertical).textFieldStyle(.plain).font(Theme.mono(12)).lineLimit(1...4)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.field))
                Button {
                    server.broadcast(text, to: target.map { [$0] } ?? [])
                } label: {
                    Label("Push", systemImage: Icons.send).font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(Theme.flame))
                }
                .buttonStyle(PressableStyle()).pointer()
                .help("Send this message from the mock server to the selected client(s)")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.faint).frame(height: 1) }
        .onChange(of: server.clients.count) { if let t = target, !server.clients.contains(where: { $0.id == t }) { target = nil } }
    }
}
