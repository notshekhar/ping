import AppKit
import SwiftUI

struct RequestScreen: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection
    @Bindable var request: PingRequest

    var body: some View {
        VStack(spacing: 0) {
            if request.isSocket {
                SocketScreen(collection: collection, request: request)
            } else if !request.isSupported {
                EmptyState(symbol: "questionmark.square.fill", title: "\(request.type.capitalized) requests aren't supported yet",
                           message: "Ping sends HTTP and GraphQL. This file is left untouched.")
            } else {
                URLBar(collection: collection, request: request)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                GeometryReader { geo in
                    let w = geo.size.width
                    let left = min(max(w * state.splitRatio, 360), w - 320)
                    HStack(spacing: 0) {
                        RequestEditor(request: request).frame(width: left)
                        ResizeHandle(axis: .horizontal, subtle: true) { d in
                            state.splitRatio = min(max((left + d) / max(w, 1), 0.25), 0.75)
                        }
                        ResponseView(request: request).frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(.top, 12)
        .environment(\.varContext, varContext)
    }

    /// Everything a `{{var}}` can resolve against, fingerprinted so fields re-colour when any of it changes.
    private var varContext: VarContext {
        var h = Hasher()
        h.combine(collection.selectedEnvironmentName)
        for kv in (collection.selectedEnvironment?.vars ?? []) + collection.settings.vars + request.vars {
            h.combine(kv.key); h.combine(kv.value); h.combine(kv.enabled)
        }
        let (c, r, s) = (collection, request, state)
        return VarContext(
            version: h.finalize(),
            environmentName: c.selectedEnvironmentName,
            resolve: { VariableResolver(request: r, collection: c).resolve($0) },
            set: { name, value in s.setVariable(name, value, request: r, collection: c) },
            names: {
                let resolver = VariableResolver(request: r, collection: c)
                var seen = Set<String>()
                return resolver.layers.flatMap { $0.values.keys.sorted() }.filter { seen.insert($0).inserted }
                    + c.dotenv.keys.sorted().map { "process.env." + $0 }
            })
    }
}

struct URLBar: View {
    @Environment(AppState.self) private var state
    let collection: PingCollection
    @Bindable var request: PingRequest
    @ViewState private var focused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                methodMenu
                Rectangle().fill(Theme.faint).frame(width: 1, height: 22)
                VarField(text: $request.url, placeholder: "https://api.example.com/users?page={{page}}",
                         fontSize: 13, onSubmit: { state.send() }, onFocusChange: { f in focused = f })
                    .frame(height: 30)
                    .padding(.horizontal, 12)
                    .onChange(of: request.url) { request.syncParamsFromURL() }
                CopyAsMenu(request: request).padding(.trailing, 6)
                SendButton(sending: request.isSending) { state.send() }
                    .help("Send (⌘↩)")
                    .padding(.trailing, 5)
            }
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(focused ? Theme.fieldFocused : Theme.field))
            .animation(.snappy(duration: 0.15), value: focused)

            let missing = VariableResolver(request: request, collection: collection).unresolved(in: request.url)
            if !missing.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
                    Text("Not defined: " + missing.map { "{{\($0)}}" }.joined(separator: ", ") +
                         (collection.selectedEnvironmentName == nil ? " · no environment selected" : "") + " · hover to add")
                        .font(Theme.rounded(11.5, .medium))
                }
                .foregroundStyle(Theme.varMissing)
                .padding(.leading, 6)
                .transition(.opacity)
            }
        }
    }

    private var methodMenu: some View {
        Menu {
            ForEach(PingRequest.methods, id: \.self) { m in
                Button(m.uppercased()) { request.method = m }
            }
        } label: {
            HStack(spacing: 5) {
                Text(request.method.uppercased())
                    .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.method(request.method))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.mutedInk)
            }
            .frame(width: 86, height: 44)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .pointer()
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct RequestEditor: View {
    @Bindable var request: PingRequest
    @ViewState private var tab = "Params"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader {
            UnderlineTabs(selection: $tab, options: [
                ("Params", "Params", request.params.filter(\.enabled).count + request.pathParams.count),
                ("Body", "Body", 0),
                ("Headers", "Headers", request.headers.filter(\.enabled).count),
                ("Auth", "Auth", 0),
                ("Vars", "Vars", request.vars.filter(\.enabled).count),
                ("Script", "Script", [request.scripts.pre, request.scripts.post].filter { !$0.isEmpty }.count),
                ("Tests", "Tests", request.assertions.filter(\.enabled).count + (request.scripts.tests.isEmpty ? 0 : 1)),
                ("Docs", "Docs", 0),
                ("Mock", "Mock", request.examples.count),
            ])
            } trailing: { EmptyView() }

            Group {
                switch tab {
                case "Params":
                    ParamsEditor(request: request)
                case "Headers":
                    KVTable(rows: $request.headers, addTitle: "Add Header")
                case "Vars":
                    KVTable(rows: $request.vars, keyPlaceholder: "Variable", addTitle: "Add Variable")
                case "Auth":
                    AuthEditor(request: request)
                case "Script":
                    ScriptEditor(request: request)
                case "Tests":
                    TestsEditor(request: request)
                case "Mock":
                    ExamplesEditor(request: request)
                case "Docs":
                    CodeCard(text: $request.docs, placeholder: "Notes about this request (Markdown)…", language: .plain)
                default:
                    BodyEditor(request: request)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

struct BodyEditor: View {
    @Environment(AppState.self) private var state
    @Bindable var request: PingRequest

    private var collectionRoot: URL {
        state.collections.first { request.fileURL.path.hasPrefix($0.root.path + "/") }?.root ?? request.fileURL.deletingLastPathComponent()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if request.type != "graphql" {
                    Menu {
                        ForEach(BodyMode.allCases.filter { $0 != .graphql }) { m in
                            Button(m.label) { request.bodyMode = m }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(BodyMode(rawValue: request.bodyModeRaw)?.label ?? request.bodyModeRaw)
                                .font(Theme.rounded(12, .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.mutedInk)
                        }
                        .padding(.horizontal, 11).frame(height: 26)
                        .background(Capsule().fill(Theme.field))
                        .contentShape(Capsule())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .pointer()
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            switch request.bodyMode {
            case .none where request.bodyModeRaw != "none":
                EmptyState(symbol: "doc.badge.gearshape.fill", title: "“\(request.bodyModeRaw)” body",
                           message: "Ping can't edit this body type yet. It's kept as-is in the file.")
            case .none:
                EmptyState(symbol: "doc.fill", title: "No body", message: "Pick JSON, form or text above to send one.")
            case .json: JSONBodyEditor(text: $request.bodyJSON)
            case .text: CodeCard(text: $request.bodyText, placeholder: "Plain text…", language: .plain)
            case .xml: CodeCard(text: $request.bodyXML, placeholder: "<xml/>", language: .xml, codeAssist: true)
            case .formUrlEncoded: KVTable(rows: $request.formFields, addTitle: "Add Field")
            case .multipartForm: MultipartEditor(rows: $request.multipart, root: collectionRoot)
            case .file: FileBodyEditor(request: request, root: collectionRoot)
            case .graphql:
                VSplitView {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("QUERY").font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
                        CodeCard(text: $request.bodyGraphQL, placeholder: "query { … }", language: .plain, codeAssist: true)
                    }
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text("VARIABLES").font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
                        CodeCard(text: $request.bodyGraphQLVars, placeholder: "{ }", codeAssist: true)
                    }
                }
            }
        }
    }
}

struct AuthEditor: View {
    @Bindable var request: PingRequest

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SegmentTabs(selection: $request.authMode, options: AuthMode.allCases.map { ($0, $0.label, 0) })
                Group {
                    switch request.authMode {
                    case .bearer:
                        field("TOKEN") { VarField(text: $request.bearerToken, placeholder: "{{token}}", fontSize: 12.5).frame(height: 22) }
                    case .basic:
                        field("USERNAME") { VarField(text: $request.basicUser, placeholder: "username", fontSize: 12.5).frame(height: 22) }
                        field("PASSWORD") { SecureField("password", text: $request.basicPass).font(Theme.mono(12.5)) }
                    case .inherit:
                        note("arrow.turn.left.up", "Uses the auth set on the parent folder or collection.")
                    case .none:
                        note("lock.open", "No Authorization header is sent.")
                    }
                }
                .transition(.opacity)
                if !["inherit", "none", "bearer", "basic"].contains(request.authModeRaw) {
                    note("exclamationmark.triangle", "“\(request.authModeRaw)” auth isn't supported yet; it's kept as-is in the file.")
                        .foregroundStyle(Theme.warn)
                }
            }
            .padding(14)
            .animation(.snappy, value: request.authModeRaw)
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
            content()
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .card(radius: 9)
        }
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.mutedInk)
            Text(text).font(Theme.rounded(12.5)).foregroundStyle(Theme.mutedInk)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 10)
    }
}

/// Query params (two-way synced with the URL) and `:path` params (names come from the URL).
struct ParamsEditor: View {
    @Bindable var request: PingRequest

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionTitle("QUERY")
                KVTable(rows: $request.params, addTitle: "Add Param", scrolls: false, onChange: request.syncURLFromParams)
                if !request.pathParams.isEmpty {
                    sectionTitle("PATH")
                    VStack(spacing: 0) {
                        ForEach($request.pathParams) { $p in
                            HStack(spacing: 10) {
                                Text(":" + p.key)
                                    .font(Theme.mono(12, .semibold))
                                    .foregroundStyle(Color(nsColor: Palette.pathParam))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Rectangle().fill(Theme.faint).frame(width: 1, height: 16)
                                VarField(text: $p.value, placeholder: "value for :\(p.key)").frame(height: 22)
                                    .frame(maxWidth: .infinity)
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 34)
                        }
                    }
                    .padding(.bottom, 14)
                } else {
                    Text("Tip: add path params like /users/:id in the URL.")
                        .font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                        .padding(.horizontal, 16).padding(.top, 2)
                }
            }
        }
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
            .padding(.horizontal, 16).padding(.top, 12)
    }
}

/// JSON body: auto-closing brackets, smart indent, `{{` completion, format / minify, live validation.
struct JSONBodyEditor: View {
    @Binding var text: String
    @ViewState private var error: String?
    @ViewState private var flash: String?

    var body: some View {
        VStack(spacing: 0) {
            CodeCard(text: $text, placeholder: "{ \"hello\": \"{{name}}\" }", language: .json, codeAssist: true)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            HStack(spacing: 8) {
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Paste JSON to auto-format it").font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                } else if let error {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Theme.varMissing)
                    Text(error).font(Theme.rounded(11, .medium)).foregroundStyle(Theme.varMissing).lineLimit(1).truncationMode(.tail)
                } else {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 10)).foregroundStyle(Theme.success)
                    Text(flash ?? "Valid JSON").font(Theme.rounded(11, .medium)).foregroundStyle(Theme.mutedInk)
                }
                Spacer(minLength: 4)
                PillButton(title: "Minify", symbol: "arrow.down.right.and.arrow.up.left") {
                    if let m = JSONFormatter.minify(text) { text = m; show("Minified") }
                }
                PillButton(title: "Format", symbol: "sparkles") { format() }
                    .keyboardShortcut("f", modifiers: [.shift, .option])
                    .help("Format JSON (⇧⌥F)")
            }
            .padding(.horizontal, 16)
            .frame(height: 36)
        }
        .onAppear { validate() }
        .onChange(of: text) {
            let t = text
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if t == text { validate() } }
        }
    }

    private func validate() { withAnimation(.snappy(duration: 0.15)) { error = JSONFormatter.validationError(text) } }

    private func format() {
        if let p = JSONFormatter.pretty(text) { text = p; show("Formatted") } else { validate() }
    }

    private func show(_ s: String) {
        flash = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if flash == s { flash = nil } }
    }
}

/// Pre-request / post-response JavaScript (QuickJS), Bruno-compatible API.
struct ScriptEditor: View {
    @Bindable var request: PingRequest
    @ViewState private var phase = "pre"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SegmentTabs(selection: $phase, options: [
                    ("pre", "Pre Request", request.scripts.pre.isEmpty ? 0 : 1),
                    ("post", "Post Response", request.scripts.post.isEmpty ? 0 : 1),
                ]).fixedSize()
                Spacer()
                Text("bru · req · res · console").font(Theme.mono(10.5)).foregroundStyle(Theme.mutedInk)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            if phase == "pre" {
                CodeCard(text: $request.scripts.pre,
                         placeholder: "// runs before the request is sent\nreq.setHeader(\"x-request-id\", Date.now().toString());",
                         language: .javascript, codeAssist: true)
            } else {
                CodeCard(text: $request.scripts.post,
                         placeholder: "// runs after the response arrives\nbru.setEnvVar(\"token\", res.body.data.token);",
                         language: .javascript, codeAssist: true)
            }
        }
    }
}

/// Test script + declarative assertions.
struct TestsEditor: View {
    @Bindable var request: PingRequest

    var body: some View {
        VSplitView {
            VStack(spacing: 0) {
                sectionHeader("ASSERTIONS", trailing: AnyView(PillButton(title: "Add", symbol: Icons.add) {
                    withAnimation(.snappy) { request.assertions.append(AssertionRow()) }
                }))
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach($request.assertions) { $a in
                            AssertionRowView(row: $a) { withAnimation(.snappy) { request.assertions.removeAll { $0.id == a.id } } }
                        }
                        if request.assertions.isEmpty {
                            Text("e.g. res.status  eq  200   ·   res.body.data.id  isDefined")
                                .font(Theme.mono(11)).foregroundStyle(Theme.mutedInk)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        }
                    }
                }
            }
            .frame(minHeight: 110, idealHeight: 180)
            VStack(spacing: 0) {
                sectionHeader("TEST SCRIPT", trailing: nil)
                CodeCard(text: $request.scripts.tests,
                         placeholder: "test(\"status is 200\", () => {\n  expect(res.status).to.equal(200);\n});",
                         language: .javascript, codeAssist: true)
            }
            .frame(minHeight: 120)
        }
    }

    private func sectionHeader(_ t: String, trailing: AnyView?) -> some View {
        HStack {
            Text(t).font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
            Spacer()
            trailing
        }
        .padding(.horizontal, 16).frame(height: 36)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

private struct AssertionRowView: View {
    @Binding var row: AssertionRow
    let delete: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            CheckBox(isOn: $row.enabled)
            VarField(text: $row.expression, placeholder: "res.status").frame(height: 22).frame(maxWidth: .infinity)
            Menu {
                ForEach(AssertionRow.operators, id: \.self) { op in Button(op) { row.op = op } }
            } label: {
                HStack(spacing: 4) {
                    Text(row.op).font(Theme.mono(11.5, .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Theme.mutedInk)
                }
                .padding(.horizontal, 8).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.track))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .pointer()
            if AssertionRow.unary.contains(row.op) {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            } else {
                VarField(text: $row.value, placeholder: "200").frame(height: 22).frame(maxWidth: .infinity)
            }
            Button(action: delete) {
                Image(systemName: Icons.delete).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovering ? Theme.danger : Theme.mutedInk.opacity(0.3)).frame(width: 22, height: 22)
            }
            .buttonStyle(PressableStyle())
            .pointer()
        }
        .opacity(row.enabled ? 1 : 0.55)
        .padding(.horizontal, 16).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.card : .clear).padding(.horizontal, 8))
        .onHover { hovering = $0 }
    }
}

// MARK: - File bodies

private func chooseFiles(multiple: Bool) -> [URL] {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = multiple
    panel.prompt = "Choose"
    return panel.runModal() == .OK ? panel.urls : []
}

/// Body type "File": send one file as the raw body (Postman's "binary").
struct FileBodyEditor: View {
    @Bindable var request: PingRequest
    let root: URL
    @ViewState private var dropping = false

    private var url: URL? { request.bodyFilePath.isEmpty ? nil : FileBody.resolve(request.bodyFilePath, root: root) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let url {
                let exists = FileManager.default.fileExists(atPath: url.path)
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(url.lastPathComponent).font(Theme.rounded(13, .semibold)).lineLimit(1)
                        Text(exists ? "\(Format.size(FileBody.size(url) ?? 0)) · \(request.bodyFilePath)" : "File not found · \(request.bodyFilePath)")
                            .font(Theme.rounded(11)).foregroundStyle(exists ? Theme.mutedInk : Theme.varMissing)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    TextAction(title: "Replace…") { pick() }
                    TextAction(title: "Remove") { request.bodyFilePath = ""; request.bodyFileContentType = "" }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.field))
                VStack(alignment: .leading, spacing: 6) {
                    Text("CONTENT-TYPE").font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
                    VarField(text: $request.bodyFileContentType, placeholder: FileBody.mimeType(for: url))
                        .frame(height: 22)
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.field))
                    Text("Leave empty to use the detected type. A Content-Type header on the request wins.")
                        .font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.badge.arrow.up").font(.system(size: 26, weight: .light)).foregroundStyle(Theme.mutedInk)
                    Text("Drop a file here").font(Theme.rounded(13, .medium))
                    Button { pick() } label: {
                        Text("Choose File…").font(Theme.rounded(12.5, .semibold))
                            .padding(.horizontal, 14).frame(height: 28)
                            .background(Capsule().fill(Theme.fieldFocused))
                    }
                    .buttonStyle(.plain).pointer()
                    Text("Sent as the raw request body, like Postman's binary body.")
                        .font(Theme.rounded(11)).foregroundStyle(Theme.mutedInk)
                }
                .frame(maxWidth: .infinity).frame(height: 190)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(dropping ? Theme.fieldFocused : Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.mutedInk.opacity(dropping ? 0.5 : 0.25), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
            }
            Spacer()
        }
        .padding(16)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            _ = providers.first?.loadObject(ofClass: URL.self) { u, _ in
                if let u { DispatchQueue.main.async { set(u) } }
            }
            return true
        }
    }

    private func pick() { if let u = chooseFiles(multiple: false).first { set(u) } }

    private func set(_ u: URL) {
        request.bodyFilePath = FileBody.storedPath(for: u, root: root)
    }
}

/// Multipart form: each part is Text or File (one or more files).
struct MultipartEditor: View {
    @Binding var rows: [KV]
    let root: URL

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if !rows.isEmpty {
                    HStack(spacing: 10) {
                        Color.clear.frame(width: 16)
                        Text("NAME").frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: 58)
                        Text("VALUE").frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: 22)
                    }
                    .font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk.opacity(0.8))
                    .padding(.horizontal, 16).padding(.bottom, 6)
                }
                ForEach($rows) { $row in
                    MultipartRow(row: $row, root: root) { withAnimation(.snappy) { rows.removeAll { $0.id == row.id } } }
                }
                HStack(spacing: 16) {
                    Button { withAnimation(.snappy) { rows.append(KV()) } } label: {
                        Label("Add Text", systemImage: "plus").font(Theme.rounded(12)).foregroundStyle(Theme.mutedInk)
                    }
                    .buttonStyle(.plain).pointer()
                    Button {
                        let urls = chooseFiles(multiple: true)
                        guard !urls.isEmpty else { return }
                        let paths = urls.map { FileBody.storedPath(for: $0, root: root) }
                        withAnimation(.snappy) { rows.append(KV(key: "file", value: "@file(" + paths.joined(separator: "|") + ")")) }
                    } label: {
                        Label("Add File", systemImage: "paperclip").font(Theme.rounded(12)).foregroundStyle(Theme.mutedInk)
                    }
                    .buttonStyle(.plain).pointer()
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.top, 10)
            }
            .padding(.vertical, 12)
        }
    }
}

private struct MultipartRow: View {
    @Binding var row: KV
    let root: URL
    let delete: () -> Void
    @ViewState private var hovering = false

    private var isFile: Bool { row.value.hasPrefix("@file(") && row.value.hasSuffix(")") }
    private var paths: [String] { isFile ? row.value.dropFirst(6).dropLast().split(separator: "|").map(String.init) : [] }

    var body: some View {
        HStack(spacing: 10) {
            CheckBox(isOn: $row.enabled)
            TextField("name", text: $row.key)
                .textFieldStyle(.plain).font(Theme.mono(12, .medium))
                .frame(maxWidth: .infinity)
            Menu {
                Button("Text") { if isFile { row.value = "" } }
                Button("File") { if !isFile { pick() } }
            } label: {
                HStack(spacing: 3) {
                    Text(isFile ? "File" : "Text").font(Theme.rounded(11, .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Theme.mutedInk)
                }
                .padding(.horizontal, 8).frame(width: 58, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.field))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().pointer()
            Group {
                if isFile {
                    HStack(spacing: 6) {
                        ForEach(paths, id: \.self) { p in
                            let u = FileBody.resolve(p, root: root)
                            let ok = FileManager.default.fileExists(atPath: u.path)
                            HStack(spacing: 4) {
                                Image(systemName: "doc.fill").font(.system(size: 9))
                                Text(u.lastPathComponent).font(Theme.rounded(11.5)).lineLimit(1)
                            }
                            .foregroundStyle(ok ? Theme.ink : Theme.varMissing)
                            .padding(.horizontal, 7).frame(height: 20)
                            .background(Capsule().fill(Theme.field))
                            .help(ok ? p : "Missing: \(p)")
                        }
                        Button { pick() } label: {
                            Text("Choose…").font(Theme.rounded(11.5)).foregroundStyle(Theme.mutedInk)
                        }
                        .buttonStyle(.plain).pointer()
                        Spacer(minLength: 0)
                    }
                } else {
                    VarField(text: $row.value, placeholder: "value").frame(height: 22)
                }
            }
            .frame(maxWidth: .infinity)
            Button(action: delete) {
                Image(systemName: Icons.delete).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovering ? Theme.danger : Theme.mutedInk.opacity(0.3)).frame(width: 22, height: 22)
            }
            .buttonStyle(PressableStyle()).pointer()
        }
        .opacity(row.enabled ? 1 : 0.55)
        .padding(.horizontal, 16).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.card : .clear).padding(.horizontal, 8))
        .onHover { hovering = $0 }
    }

    private func pick() {
        let urls = chooseFiles(multiple: true)
        guard !urls.isEmpty else { return }
        row.value = "@file(" + urls.map { FileBody.storedPath(for: $0, root: root) }.joined(separator: "|") + ")"
        if row.key.isEmpty { row.key = "file" }
    }
}
