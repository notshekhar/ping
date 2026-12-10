import Foundation
import Observation
import Yams

/// One row of a name/value table (headers, params, vars, form fields).
struct KV: Identifiable, Hashable {
    var id = UUID()
    var key: String = ""
    var value: String = ""
    var enabled: Bool = true
    /// The original YAML entry, so extra fields (description, contentType, typed values…) survive edits.
    var node: Node?

    init(key: String = "", value: String = "", enabled: Bool = true, node: Node? = nil) {
        self.key = key; self.value = value; self.enabled = enabled; self.node = node
    }

    /// Multipart part content type, e.g. `application/json`.
    var contentType: String { node?[key: "contentType"]?.text ?? "" }

    static func == (a: KV, b: KV) -> Bool { a.id == b.id && a.key == b.key && a.value == b.value && a.enabled == b.enabled }
    func hash(into h: inout Hasher) { h.combine(id) }

    // MARK: YAML

    /// `- name: x / value: y / disabled: true`. Typed values (`value: {type: number, data: "1"}`) read their `data`.
    init(yaml n: Node) {
        let v = n[key: "value"]
        let value: String
        if let t = v?.text { value = t }
        else if let data = v?[key: "data"]?.text { value = data }
        else if let seq = v?.sequence { value = "@file(" + seq.compactMap(\.text).joined(separator: "|") + ")" }
        else { value = "" }
        self.init(key: n[key: "name"]?.text ?? "", value: value, enabled: !(n[key: "disabled"]?.isTrue ?? false), node: n)
    }

    /// Serialize back, keeping whatever else was on the original entry.
    func yaml(multipart: Bool = false) -> Node {
        var n = node?.mapping != nil ? node! : .map
        n.set("name", .str(key, keeping: n[key: "name"]))
        if multipart, value.hasPrefix("@file("), value.hasSuffix(")") {
            n.set("type", .str("file"))
            let paths = value.dropFirst(6).dropLast().split(separator: "|").map { Node.str(String($0)) }
            n.set("value", Node(paths))
        } else {
            if multipart { n.set("type", .str("text")) }
            if var typed = n[key: "value"], typed.mapping != nil {
                typed.set("data", .str(value, keeping: typed[key: "data"]))
                n.set("value", typed)
            } else {
                n.set("value", .str(value, keeping: n[key: "value"]))
            }
        }
        n.set("disabled", enabled ? nil : .bool(true))
        return n
    }
}

extension Array where Element == KV {
    init(yaml: Node?) { self = yaml?.sequence?.map(KV.init(yaml:)) ?? [] }

    var meaningful: [KV] { filter { !$0.key.isEmpty || !$0.value.isEmpty } }

    /// A YAML sequence, or `nil` when empty (so the key gets dropped).
    func yaml(multipart: Bool = false) -> Node? {
        let rows = meaningful
        return rows.isEmpty ? nil : Node(rows.map { $0.yaml(multipart: multipart) })
    }
}

enum BodyMode: String, CaseIterable, Identifiable {
    case none, json, text, xml
    case formUrlEncoded = "form-urlencoded"
    case multipartForm = "multipart-form"
    case file
    case graphql
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: "No Body"
        case .json: "JSON"
        case .text: "Text"
        case .xml: "XML"
        case .formUrlEncoded: "Form URL Encoded"
        case .multipartForm: "Multipart Form"
        case .file: "File"
        case .graphql: "GraphQL"
        }
    }
}

enum AuthMode: String, CaseIterable, Identifiable {
    case inherit, none, bearer, basic
    var id: String { rawValue }
    var label: String {
        switch self {
        case .inherit: "Inherit"
        case .none: "No Auth"
        case .bearer: "Bearer Token"
        case .basic: "Basic Auth"
        }
    }
}

/// Auth as stored in YAML: the scalar `inherit`, a mapping with `type`, or absent.
struct AuthConfig {
    var mode: String
    var bearerToken = ""
    var basicUser = ""
    var basicPass = ""

    init(mode: String) { self.mode = mode }

    init(yaml n: Node?, whenMissing: String) {
        guard let n else { self.init(mode: whenMissing); return }
        if let t = n.text { self.init(mode: t.isEmpty ? whenMissing : t); return }
        self.init(mode: n[key: "type"]?.text ?? whenMissing)
        bearerToken = n[key: "token"]?.text ?? ""
        basicUser = n[key: "username"]?.text ?? ""
        basicPass = n[key: "password"]?.text ?? ""
    }

    /// `original` is kept for auth types Ping doesn't edit, and to preserve extra keys.
    func yaml(original: Node?) -> Node? {
        switch mode {
        case "none": return (original?[key: "type"]?.text == "none" || original?.text == "none") ? original : nil
        case "inherit": return .str("inherit")
        case "bearer", "basic":
            var n = (original?.mapping != nil && original?[key: "type"]?.text == mode) ? original! : .map
            n.set("type", .str(mode))
            if mode == "bearer" { n.set("token", .str(bearerToken, keeping: n[key: "token"])) }
            else {
                n.set("username", .str(basicUser, keeping: n[key: "username"]))
                n.set("password", .str(basicPass, keeping: n[key: "password"]))
            }
            return n
        default: return original
        }
    }
}

/// Headers / auth / vars that apply to everything below a collection (`ping.yml`) or folder (`folder.yml`).
struct ScopeSettings {
    var headers: [KV] = []
    var vars: [KV] = []
    var auth = AuthConfig(mode: "inherit")
    var scripts = Scripts()
    var name = ""

    init() {}
    /// Folders inherit by default; a collection with no auth means no auth.
    init(doc: Node, defaultAuth: String = "inherit") {
        let r = doc[key: "request"]
        headers = [KV](yaml: r?[key: "headers"])
        vars = [KV](yaml: r?[key: "variables"])
        auth = AuthConfig(yaml: r?[key: "auth"], whenMissing: defaultAuth)
        scripts = Scripts(yaml: r?[key: "scripts"])
        name = doc.get(path: ["info", "name"])?.text ?? ""
    }
}

/// `scripts:` list — before-request / after-response / tests.
struct Scripts: Equatable {
    var pre = ""
    var post = ""
    var tests = ""

    init() {}
    init(yaml: Node?) {
        for s in yaml?.sequence ?? [] {
            let code = s[key: "code"]?.text ?? ""
            switch s[key: "type"]?.text {
            case "before-request": pre = code
            case "after-response": post = code
            case "tests": tests = code
            default: break
            }
        }
    }

    var isEmpty: Bool { [pre, post, tests].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    /// Rewrites the list, keeping entries of other types and the original node styles.
    func yaml(original: Node?) -> Node? {
        var out: [Node] = []
        var written = Set<String>()
        func entry(_ type: String, _ code: String, _ old: Node?) -> Node? {
            guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            var n = old?.mapping != nil ? old! : .map
            n.set("type", .str(type, keeping: n[key: "type"]))
            n.set("code", .block(code, keeping: n[key: "code"]))
            return n
        }
        let mine = ["before-request": pre, "after-response": post, "tests": tests]
        for s in original?.sequence ?? [] {
            let t = s[key: "type"]?.text ?? ""
            if let code = mine[t] {
                written.insert(t)
                if let n = entry(t, code, s) { out.append(n) }
            } else {
                out.append(s)
            }
        }
        for t in ["before-request", "after-response", "tests"] where !written.contains(t) {
            if let n = entry(t, mine[t]!, nil) { out.append(n) }
        }
        return out.isEmpty ? nil : Node(out)
    }
}

/// One declarative check, e.g. `res.status eq 200`.
struct AssertionRow: Identifiable, Hashable {
    var id = UUID()
    var expression = ""
    var op = "eq"
    var value = ""
    var enabled = true
    var node: Node?

    static let operators = ["eq", "neq", "gt", "gte", "lt", "lte", "in", "notIn", "contains", "notContains", "length",
                            "matches", "notMatches", "startsWith", "endsWith", "between", "isEmpty", "isNotEmpty",
                            "isNull", "isUndefined", "isDefined", "isTruthy", "isFalsy", "isJson", "isNumber",
                            "isString", "isBoolean", "isArray"]
    static let unary: Set<String> = ["isEmpty", "isNotEmpty", "isNull", "isUndefined", "isDefined", "isTruthy", "isFalsy",
                                     "isJson", "isNumber", "isString", "isBoolean", "isArray"]

    init() {}
    init(yaml n: Node) {
        expression = n[key: "expression"]?.text ?? ""
        op = n[key: "operator"]?.text ?? "eq"
        value = n[key: "value"]?.text ?? ""
        enabled = !(n[key: "disabled"]?.isTrue ?? false)
        node = n
    }

    static func == (a: AssertionRow, b: AssertionRow) -> Bool {
        a.id == b.id && a.expression == b.expression && a.op == b.op && a.value == b.value && a.enabled == b.enabled
    }
    func hash(into h: inout Hasher) { h.combine(id) }

    func yaml() -> Node {
        var n = node?.mapping != nil ? node! : .map
        n.set("expression", .str(expression, keeping: n[key: "expression"]))
        n.set("operator", .str(op, keeping: n[key: "operator"]))
        n.set("value", Self.unary.contains(op) ? nil : .str(value, keeping: n[key: "value"]))
        n.set("disabled", enabled ? nil : .bool(true))
        return n
    }

    var json: [String: Any] { ["expression": expression, "operator": op, "value": Self.unary.contains(op) ? NSNull() : value] }
}

// MARK: - Request

@Observable
final class PingRequest {
    static let methods = ["get", "post", "put", "patch", "delete", "options", "head"]

    var fileURL: URL
    /// Cheap fingerprint of the editable fields as last saved; comparing it is far cheaper than re-serializing.
    private var savedSnapshot: Snapshot?
    /// The request name as last saved (for deciding whether a save should rename the file).
    private(set) var savedName = ""
    /// The file text this request was last read from / saved as (to keep its blank-line style).
    private var sourceText = ""
    private var doc: Node

    var name: String
    var seq: Int
    var type: String
    var method: String
    var url: String
    var params: [KV]
    /// `:name` segments in the URL path, Bruno-style. Names follow the URL; values are edited in the Params tab.
    var pathParams: [KV]
    /// Order of param types in the file ("query" / "path"), so saving keeps them interleaved as written.
    private var paramTypeOrder: [String] = []
    var headers: [KV]
    var vars: [KV]
    var bodyModeRaw: String
    var bodyJSON = ""
    var bodyText = ""
    var bodyXML = ""
    var bodyGraphQL = ""
    var bodyGraphQLVars = ""
    var formFields: [KV] = []
    var multipart: [KV] = []
    /// Body type `file`: the selected file (relative to the collection, or absolute) and its content type.
    var bodyFilePath = ""
    var bodyFileContentType = ""
    var authModeRaw: String
    var bearerToken: String
    var basicUser: String
    var basicPass: String
    var docs: String
    /// `info.description`, shown in search.
    var summary: String
    var scripts: Scripts
    var assertions: [AssertionRow]
    /// Saved responses — what the mock server answers with (`examples:` in the file).
    var examples: [MockExample]
    /// WebSocket / UDP: saved messages, Socket.IO mode, and how the mock answers.
    var messages: [SocketMessage] = []
    var socketIO = false
    var socketMock = SocketMock()
    /// Live WebSocket / UDP connection.
    var socket: SocketSession?
    /// The message being composed (not saved to the file until added to `messages`).
    var socketDraft = SocketMessage(type: "json", data: "{\n  \n}")
    /// Logs / test results / errors from the last run.
    var scriptReport: ScriptReport?

    // Runtime state
    var response: HTTPResponse?
    /// Live events while (and after) a `text/event-stream` response is streaming.
    var stream: EventStream?
    /// Parsed / formatted view of `response`, built off the main thread.
    var responseDoc: ResponseDocument?
    var isSending = false
    var task: Task<Void, Never>?

    /// Key of the section holding method/url/headers/body/auth.
    private var section: String { type == "graphql" ? "graphql" : isSocket ? type : "http" }

    init(fileURL: URL, text: String) {
        self.fileURL = fileURL
        let d = YAMLFile.load(text)
        doc = d
        sourceText = text
        let info = d[key: "info"]
        name = info?[key: "name"]?.text ?? fileURL.deletingPathExtension().lastPathComponent
        seq = Int(info?[key: "seq"]?.text ?? "") ?? 0
        let t = info?[key: "type"]?.text
            ?? (d[key: "graphql"] != nil ? "graphql" : d[key: "grpc"] != nil ? "grpc" : d[key: "websocket"] != nil ? "websocket" : "http")
        type = t
        let s = d[key: t == "graphql" ? "graphql" : (t == "websocket" || t == "udp") ? t : "http"]
        method = (s?[key: "method"]?.text ?? (t == "graphql" ? "post" : "get")).lowercased()
        url = s?[key: "url"]?.text ?? ""

        let allParams = s?[key: "params"]?.sequence.map(Array.init) ?? []
        params = allParams.filter { ($0[key: "type"]?.text ?? "query") == "query" }.map(KV.init(yaml:))
        pathParams = allParams.filter { $0[key: "type"]?.text == "path" }.map(KV.init(yaml:))
        paramTypeOrder = allParams.map { $0[key: "type"]?.text == "path" ? "path" : "query" }
        headers = [KV](yaml: s?[key: "headers"])
        vars = [KV](yaml: d.get(path: ["runtime", "variables"]))

        let body = s?[key: "body"]
        if t == "graphql" {
            bodyModeRaw = "graphql"
            bodyGraphQL = body?[key: "query"]?.text ?? ""
            bodyGraphQLVars = body?[key: "variables"]?.text ?? ""
        } else {
            let mode = body?[key: "type"]?.text ?? "none"
            bodyModeRaw = mode
            let data = body?[key: "data"]
            switch mode {
            case "json": bodyJSON = data?.text ?? ""
            case "text": bodyText = data?.text ?? ""
            case "xml": bodyXML = data?.text ?? ""
            case "form-urlencoded": formFields = [KV](yaml: data)
            case "multipart-form": multipart = [KV](yaml: data)
            case "file":
                let files = data?.sequence.map(Array.init) ?? []
                let chosen = files.first { $0[key: "selected"]?.isTrue ?? false } ?? files.first
                bodyFilePath = chosen?[key: "filePath"]?.text ?? ""
                bodyFileContentType = chosen?[key: "contentType"]?.text ?? ""
            default: break
            }
        }

        let auth = AuthConfig(yaml: s?[key: "auth"], whenMissing: "none")
        authModeRaw = auth.mode
        bearerToken = auth.bearerToken
        basicUser = auth.basicUser
        basicPass = auth.basicPass
        docs = d[key: "docs"]?.text ?? ""
        summary = info?[key: "description"]?.text ?? ""
        scripts = Scripts(yaml: d.get(path: ["runtime", "scripts"]))
        assertions = d.get(path: ["runtime", "assertions"])?.sequence?.map(AssertionRow.init(yaml:)) ?? []
        examples = d[key: "examples"]?.sequence?.map(MockExample.init(yaml:)) ?? []
        messages = s?[key: "messages"]?.sequence?.map(SocketMessage.init(yaml:)) ?? []
        socketIO = s?[key: "socketio"]?.isTrue ?? false
        socketMock = SocketMock(yaml: d[key: "mock"])
        syncPathParamsFromURL()
        savedSnapshot = snapshot
        savedName = name
    }

    var isSupported: Bool { type == "http" || type == "graphql" }
    var isSocket: Bool { type == "websocket" || type == "udp" }
    var isDirty: Bool { snapshot != savedSnapshot }

    struct Snapshot: Equatable {
        var strings: [String]
        var tables: [[String]]
    }

    private static func flat(_ kvs: [KV]) -> [String] { kvs.flatMap { [$0.key, $0.value, $0.enabled ? "1" : "0"] } }

    var snapshot: Snapshot {
        Snapshot(
            strings: [name, String(seq), type, method, url, bodyModeRaw, bodyJSON, bodyText, bodyXML, bodyFilePath, bodyFileContentType,
                      bodyGraphQL, bodyGraphQLVars, authModeRaw, bearerToken, basicUser, basicPass, docs],
            tables: [[scripts.pre, scripts.post, scripts.tests],
                     assertions.flatMap { [$0.expression, $0.op, $0.value, $0.enabled ? "1" : "0"] },
                     Self.flat(params), Self.flat(pathParams), Self.flat(headers), Self.flat(vars), Self.flat(formFields), Self.flat(multipart),
                     examples.flatMap(\.fingerprint) + [String(examples.count)],
                     messages.flatMap(\.fingerprint) + [String(messages.count), socketIO ? "1" : "0"] + socketMock.fingerprint])
    }

    var bodyMode: BodyMode {
        get { BodyMode(rawValue: bodyModeRaw) ?? .none }
        set { bodyModeRaw = newValue.rawValue }
    }

    var authMode: AuthMode {
        get { AuthMode(rawValue: authModeRaw) ?? .inherit }
        set { authModeRaw = newValue.rawValue }
    }

    func serialize() -> String {
        var d = doc
        d.set(path: ["info", "name"], .str(name, keeping: d.get(path: ["info", "name"])))
        d.set(path: ["info", "type"], .str(type, keeping: d.get(path: ["info", "type"])))
        if d.get(path: ["info", "seq"]) != nil || seq != 0 { d.set(path: ["info", "seq"], .int(seq)) }

        if isSocket { return serializeSocket(d) }
        guard isSupported else { return YAMLFile.dump(d, like: sourceText) }
        var s = d[key: section] ?? .map
        s.set("method", .str(method.uppercased(), keeping: s[key: "method"]))
        s.set("url", .str(url, keeping: s[key: "url"]))
        s.set("headers", headers.yaml())
        var queries = params.meaningful.map { kv -> Node in
            var n = kv.yaml(); n.set("type", .str("query", keeping: n[key: "type"])); return n
        }
        // Path params: skip empty ones the file never had (URL has `:id` but nobody filled it in).
        var paths = pathParams.filter { !$0.key.isEmpty && ($0.node != nil || !$0.value.isEmpty) }.map { kv -> Node in
            var n = kv.yaml(); n.set("disabled", nil); n.set("type", .str("path", keeping: n[key: "type"])); return n
        }
        var p: [Node] = []
        for t in paramTypeOrder {
            if t == "path", !paths.isEmpty { p.append(paths.removeFirst()) }
            else if t == "query", !queries.isEmpty { p.append(queries.removeFirst()) }
        }
        p += queries + paths
        s.set("params", p.isEmpty ? nil : Node(p))

        let oldBody = s[key: "body"]
        if type == "graphql" {
            var b = oldBody?.mapping != nil ? oldBody! : .map
            b.set("query", bodyGraphQL.isEmpty ? nil : .str(bodyGraphQL, keeping: b[key: "query"]))
            b.set("variables", bodyGraphQLVars.isEmpty ? nil : .str(bodyGraphQLVars, keeping: b[key: "variables"]))
            s.set("body", b.mapping?.isEmpty == false ? b : nil)
        } else if let mode = BodyMode(rawValue: bodyModeRaw) {
            var b = (oldBody?[key: "type"]?.text == bodyModeRaw) ? oldBody! : .map
            b.set("type", .str(bodyModeRaw, keeping: b[key: "type"]))
            switch mode {
            case .none, .graphql: s.set("body", oldBody?[key: "type"]?.text == "none" ? oldBody : nil)
            case .json: b.set("data", .block(bodyJSON, keeping: b[key: "data"])); s.set("body", b)
            case .text: b.set("data", .block(bodyText, keeping: b[key: "data"])); s.set("body", b)
            case .xml: b.set("data", .block(bodyXML, keeping: b[key: "data"])); s.set("body", b)
            case .formUrlEncoded: b.set("data", formFields.yaml()); s.set("body", b)
            case .multipartForm: b.set("data", multipart.yaml(multipart: true)); s.set("body", b)
            case .file:
                // Keep every listed file; mark ours as the selected one.
                var files = b[key: "data"]?.sequence.map(Array.init) ?? []
                if !bodyFilePath.isEmpty {
                    if let i = files.firstIndex(where: { $0[key: "filePath"]?.text == bodyFilePath }) {
                        files[i].set("contentType", .str(bodyFileContentType, keeping: files[i][key: "contentType"]))
                    } else {
                        var n = Node.map
                        n.set("filePath", .str(bodyFilePath)); n.set("contentType", .str(bodyFileContentType))
                        files.append(n)
                    }
                    for i in files.indices {
                        let selected = files[i][key: "filePath"]?.text == bodyFilePath
                        files[i].set("selected", .bool(selected))
                    }
                }
                b.set("data", files.isEmpty ? nil : Node(files))
                s.set("body", b)
            }
        } // other body types (file, sparql…) are left untouched

        var auth = AuthConfig(mode: authModeRaw)
        auth.bearerToken = bearerToken; auth.basicUser = basicUser; auth.basicPass = basicPass
        s.set("auth", auth.yaml(original: s[key: "auth"]))
        d.set(section, s)

        d.set(path: ["runtime", "variables"], vars.yaml())
        d.set(path: ["runtime", "scripts"], scripts.yaml(original: d.get(path: ["runtime", "scripts"])))
        let asserts = assertions.filter { !$0.expression.isEmpty }.map { $0.yaml() }
        d.set(path: ["runtime", "assertions"], asserts.isEmpty ? nil : Node(asserts))
        d.set("docs", docs.isEmpty ? nil : .block(docs, keeping: d[key: "docs"]))
        d.set("examples", examples.isEmpty ? nil : Node(examples.map { $0.yaml() }))
        return YAMLFile.dump(d, like: sourceText)
    }

    private func serializeSocket(_ doc: Node) -> String {
        var d = doc
        var s = d[key: section] ?? .map
        s.set("url", .str(url, keeping: s[key: "url"]))
        if type == "websocket" {
            s.set("headers", headers.yaml())
            var auth = AuthConfig(mode: authModeRaw)
            auth.bearerToken = bearerToken; auth.basicUser = basicUser; auth.basicPass = basicPass
            s.set("auth", auth.yaml(original: s[key: "auth"]))
            s.set("socketio", socketIO ? .bool(true) : nil)
        }
        s.set("messages", messages.isEmpty ? nil : Node(messages.map { $0.yaml() }))
        d.set(section, s)
        d.set(path: ["runtime", "variables"], vars.yaml())
        d.set("docs", docs.isEmpty ? nil : .block(docs, keeping: d[key: "docs"]))
        d.set("mock", socketMock.yaml())
        return YAMLFile.dump(d, like: sourceText)
    }

    func markSaved(_ text: String) {
        doc = YAMLFile.load(text)
        sourceText = text
        savedSnapshot = snapshot
        savedName = name
    }

    func revert() throws {
        adopt(PingRequest(fileURL: fileURL, text: try String(contentsOf: fileURL, encoding: .utf8)))
    }

    func adoptDiskChanges(_ fresh: PingRequest) -> Bool {
        guard fresh.sourceText != sourceText, !isDirty else { return false }
        adopt(fresh)
        savedName = name
        return true
    }

    private func adopt(_ f: PingRequest) {
        doc = f.doc; sourceText = f.sourceText
        name = f.name; seq = f.seq; type = f.type; method = f.method; url = f.url
        params = f.params; pathParams = f.pathParams; paramTypeOrder = f.paramTypeOrder; headers = f.headers; vars = f.vars
        bodyModeRaw = f.bodyModeRaw; bodyJSON = f.bodyJSON; bodyText = f.bodyText; bodyXML = f.bodyXML
        bodyGraphQL = f.bodyGraphQL; bodyGraphQLVars = f.bodyGraphQLVars
        formFields = f.formFields; multipart = f.multipart
        bodyFilePath = f.bodyFilePath; bodyFileContentType = f.bodyFileContentType
        authModeRaw = f.authModeRaw; bearerToken = f.bearerToken
        basicUser = f.basicUser; basicPass = f.basicPass; docs = f.docs
        scripts = f.scripts; assertions = f.assertions; summary = f.summary; examples = f.examples
        messages = f.messages; socketIO = f.socketIO; socketMock = f.socketMock
        savedSnapshot = snapshot
    }

    /// YAML for a brand-new request file.
    static func template(name: String, seq: Int, type: String = "http") -> String {
        var d = Node.map
        d.set(path: ["info", "name"], .str(name))
        d.set(path: ["info", "type"], .str(type))
        d.set(path: ["info", "seq"], .int(seq))
        if type == "websocket" || type == "udp" {
            d.set(path: [type, "url"], .str(type == "udp" ? "udp://127.0.0.1:4010" : "wss://echo.websocket.org"))
            var m = Node.map
            m.set("name", .str("Hello")); m.set("type", .str("json")); m.set("data", .block("{\n  \"type\": \"hello\"\n}", keeping: nil))
            d.set(path: [type, "messages"], Node([m]))
            return YAMLFile.dump(d)
        }
        d.set(path: ["http", "method"], .str("GET"))
        d.set(path: ["http", "url"], .str(""))
        d.set(path: ["http", "auth"], .str("inherit"))
        return YAMLFile.dump(d)
    }

    // MARK: URL <-> params sync

    private static let pathParamRegex = try! NSRegularExpression(pattern: #"(?<=/):([A-Za-z_][A-Za-z0-9_-]*)"#)

    /// `:name` segments in the path part of a URL.
    static func pathParamNames(in url: String) -> [String] {
        let path = String(url.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        let ns = path as NSString
        var seen = Set<String>()
        return pathParamRegex.matches(in: path, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
            .filter { seen.insert($0).inserted }
    }

    /// Keep the path-param table in step with the `:names` in the URL (values survive renames of other params).
    func syncPathParamsFromURL() {
        let names = Self.pathParamNames(in: url)
        guard names != pathParams.map(\.key) else { return }
        let old = Dictionary(pathParams.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        pathParams = names.map { old[$0] ?? KV(key: $0, value: "") }
    }

    /// Called when the URL text changes: rebuild enabled query params from it, keep disabled ones.
    func syncParamsFromURL() {
        syncPathParamsFromURL()
        let parsed = Self.queryItems(of: url)
        let current = params.filter(\.enabled).map { [$0.key, $0.value] }
        guard parsed.map({ [$0.0, $0.1] }) != current else { return }
        var reused = params.filter(\.enabled)
        var newEnabled: [KV] = []
        for (k, v) in parsed {
            if let i = reused.firstIndex(where: { $0.key == k && $0.value == v }) {
                newEnabled.append(reused.remove(at: i))
            } else if let i = reused.firstIndex(where: { $0.key == k }) {
                var kv = reused.remove(at: i); kv.value = v; newEnabled.append(kv)
            } else {
                newEnabled.append(KV(key: k, value: v))
            }
        }
        params = newEnabled + params.filter { !$0.enabled }
    }

    /// Called when the params table changes: rewrite the URL's query string.
    func syncURLFromParams() {
        let base = url.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let q = params.filter { $0.enabled && !$0.key.isEmpty }
            .map { $0.value.isEmpty ? $0.key : "\($0.key)=\($0.value)" }
            .joined(separator: "&")
        let newURL = q.isEmpty ? base : base + "?" + q
        if newURL != url { url = newURL }
    }

    static func queryItems(of url: String) -> [(String, String)] {
        guard let q = url.split(separator: "?", maxSplits: 1).dropFirst().first else { return [] }
        let noFragment = q.split(separator: "#", maxSplits: 1).first ?? ""
        return noFragment.split(separator: "&").map { pair in
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            return (String(kv[0]), kv.count > 1 ? String(kv[1]) : "")
        }
    }
}

// MARK: - Environment

@Observable
final class PingEnvironment: Identifiable {
    var fileURL: URL
    var name: String
    var vars: [KV]
    var secretKeys: Set<String>
    private var doc: Node
    private var sourceText: String
    var id: URL { fileURL }

    init(fileURL: URL, text: String) {
        self.fileURL = fileURL
        let d = YAMLFile.load(text)
        doc = d
        sourceText = text
        name = d[key: "name"]?.text ?? fileURL.deletingPathExtension().lastPathComponent
        let entries = d[key: "variables"]?.sequence.map(Array.init) ?? []
        vars = entries.map(KV.init(yaml:))
        // Secret values never go to disk; Ping keeps them in memory for the session.
        secretKeys = Set(entries.filter { $0[key: "secret"]?.isTrue ?? false }.compactMap { $0[key: "name"]?.text })
    }

    func save() throws {
        var d = doc
        d.set("name", .str(name))
        let rows = vars.meaningful.map { kv -> Node in
            guard secretKeys.contains(kv.key) else { return kv.yaml() }
            var n = kv.yaml()
            n.set("value", nil)
            n.set("secret", .bool(true))
            return n
        }
        d.set("variables", rows.isEmpty ? nil : Node(rows))
        let text = YAMLFile.dump(d)
        try text.write(to: fileURL, atomically: true, encoding: .utf8)
        doc = d
        sourceText = text
    }

    func adoptDiskChanges(_ text: String) -> Bool {
        guard text != sourceText else { return false }
        let fresh = PingEnvironment(fileURL: fileURL, text: text)
        let secretValues = Dictionary(vars.filter { secretKeys.contains($0.key) }.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
        doc = fresh.doc
        sourceText = text
        name = fresh.name
        secretKeys = fresh.secretKeys
        vars = fresh.vars.map { kv in
            guard kv.value.isEmpty, fresh.secretKeys.contains(kv.key), let kept = secretValues[kv.key] else { return kv }
            var restored = kv
            restored.value = kept
            return restored
        }
        return true
    }
}

// MARK: - Tree

@Observable
final class TreeNode: Identifiable {
    enum Kind { case folder, request }
    let id: URL
    var name: String
    let kind: Kind
    var seq: Int
    var children: [TreeNode]?
    var request: PingRequest?

    init(id: URL, name: String, kind: Kind, seq: Int = 0, children: [TreeNode]? = nil, request: PingRequest? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.seq = seq; self.children = children; self.request = request
    }
}
