import Foundation
import Yams

/// A saved response for a request — what the mock server answers with.
///
/// Stored in the request file under `examples:` (the key Bruno's OpenCollection uses), with Ping's
/// mock-only settings under `mock:` so other tools ignore them:
///
/// ```yaml
/// examples:
///   - name: Found
///     response:
///       status: 200
///       headers:
///         - name: Content-Type
///           value: application/json
///       body:
///         type: json
///         data: |-
///           { "id": "{{request.params.id}}", "email": "{{$randomEmail}}" }
///     mock:
///       delay: 120
///       default: true
///       when:
///         - in: query
///           name: status
///           value: active
/// ```
struct MockExample: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var status: Int
    var headers: [KV]
    var bodyType: String
    var body: String
    var delayMs: Int
    var isDefault: Bool
    var rules: [MockRule]
    /// SSE examples: gap between events, and whether to start over after the last one.
    var intervalMs: Int = 1000
    var loop: Bool = false
    /// The original YAML entry, so fields Ping doesn't edit (description, request…) survive.
    var node: Node?

    init(name: String = "Example", status: Int = 200, headers: [KV] = [], bodyType: String = "json", body: String = "",
         delayMs: Int = 0, isDefault: Bool = false, rules: [MockRule] = [], node: Node? = nil) {
        self.name = name; self.status = status; self.headers = headers; self.bodyType = bodyType; self.body = body
        self.delayMs = delayMs; self.isDefault = isDefault; self.rules = rules; self.node = node
    }

    static func == (a: MockExample, b: MockExample) -> Bool { a.id == b.id && a.fingerprint == b.fingerprint }

    /// Everything editable, for dirty tracking.
    var fingerprint: [String] {
        [name, String(status), bodyType, body, String(delayMs), isDefault ? "1" : "0", String(intervalMs), loop ? "1" : "0"]
            + headers.flatMap { [$0.key, $0.value, $0.enabled ? "1" : "0"] }
            + rules.flatMap { [$0.source.rawValue, $0.name, $0.value, $0.enabled ? "1" : "0"] }
    }

    var contentType: String {
        headers.first { $0.enabled && $0.key.lowercased() == "content-type" }?.value ?? Self.contentType(for: bodyType)
    }

    static func contentType(for bodyType: String) -> String {
        switch bodyType {
        case "json": return "application/json"
        case "xml": return "application/xml"
        case "html": return "text/html; charset=utf-8"
        case "sse": return "text/event-stream"
        default: return "text/plain; charset=utf-8"
        }
    }

    static func bodyType(forContentType ct: String) -> String {
        let c = ct.lowercased()
        if c.contains("event-stream") { return "sse" }
        if c.contains("json") { return "json" }
        if c.contains("xml") { return "xml" }
        if c.contains("html") { return "html" }
        return "text"
    }

    /// SSE body → one text block per event (blank-line separated). Plain lines become `data:` lines.
    static func eventBlocks(_ body: String) -> [String] {
        body.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .newlines) }
            .filter { !$0.isEmpty }
            .map { block in
                let fields = ["data:", "event:", "id:", "retry:", ":"]
                return block.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
                    fields.contains { line.hasPrefix($0) } ? String(line) : "data: " + line
                }.joined(separator: "\n") + "\n\n"
            }
    }

    /// Builds an example from a real response (headers that only make sense on the wire are dropped).
    init(response r: HTTPResponse, name: String) {
        let skip: Set<String> = ["content-length", "content-encoding", "transfer-encoding", "connection", "date",
                                 "keep-alive", "set-cookie", "server", "via", "alt-svc", "strict-transport-security"]
        let keep = r.headers.filter { !skip.contains($0.0.lowercased()) && !$0.0.lowercased().hasPrefix("x-amz") && !$0.0.lowercased().hasPrefix("cf-") }
        let type = Self.bodyType(forContentType: r.contentType)
        var body = r.bodyString
        if type == "json" { body = JSONFormatter.pretty(body) ?? body }
        self.init(name: name, status: r.status, headers: keep.map { KV(key: $0.0, value: $0.1) }, bodyType: type, body: body)
    }

    // MARK: YAML

    init(yaml n: Node) {
        let r = n[key: "response"]
        let m = n[key: "mock"]
        self.init(
            name: n[key: "name"]?.text ?? "Example",
            status: Int(r?[key: "status"]?.text ?? "") ?? 200,
            headers: [KV](yaml: r?[key: "headers"]),
            bodyType: r?.get(path: ["body", "type"])?.text ?? "json",
            body: r?.get(path: ["body", "data"])?.text ?? "",
            delayMs: Int(m?[key: "delay"]?.text ?? "") ?? 0,
            isDefault: m?[key: "default"]?.isTrue ?? false,
            rules: m?[key: "when"]?.sequence?.map(MockRule.init(yaml:)) ?? [],
            node: n)
        intervalMs = Int(m?[key: "interval"]?.text ?? "") ?? 1000
        loop = m?[key: "loop"]?.isTrue ?? false
    }

    func yaml() -> Node {
        var n = node ?? .map
        n.set("name", .str(name, keeping: n[key: "name"]))
        var r = n[key: "response"] ?? .map
        r.set("status", .int(status))
        r.set("statusText", r[key: "statusText"] == nil ? nil : .str(HTTPRunner.reason(status)))
        r.set("headers", headers.yaml())
        var b = r[key: "body"] ?? .map
        b.set("type", .str(bodyType, keeping: b[key: "type"]))
        b.set("data", body.isEmpty ? nil : .block(body, keeping: b[key: "data"]))
        r.set("body", b)
        n.set("response", r)

        var m = n[key: "mock"] ?? .map
        m.set("delay", delayMs > 0 ? .int(delayMs) : nil)
        m.set("default", isDefault ? .bool(true) : nil)
        m.set("interval", bodyType == "sse" && intervalMs != 1000 ? .int(intervalMs) : nil)
        m.set("loop", bodyType == "sse" && loop ? .bool(true) : nil)
        let when = rules.filter { !$0.name.isEmpty || $0.source == .body }.map { $0.yaml() }
        m.set("when", when.isEmpty ? nil : Node(when))
        n.set("mock", m.mapping?.isEmpty == false ? m : nil)
        return n
    }
}

/// "Answer with this example only when …" — e.g. `query.status == active`.
struct MockRule: Identifiable, Equatable {
    enum Source: String, CaseIterable { case query, header, param, body }
    var id = UUID()
    var source: Source = .query
    var name = ""
    var value = ""
    var enabled = true

    init(source: Source = .query, name: String = "", value: String = "", enabled: Bool = true) {
        self.source = source; self.name = name; self.value = value; self.enabled = enabled
    }

    init(yaml n: Node) {
        self.init(source: Source(rawValue: n[key: "in"]?.text ?? "query") ?? .query,
                  name: n[key: "name"]?.text ?? "", value: n[key: "value"]?.text ?? "",
                  enabled: !(n[key: "disabled"]?.isTrue ?? false))
    }

    func yaml() -> Node {
        var n = Node.map
        n.set("in", .str(source.rawValue))
        n.set("name", .str(name))
        n.set("value", .str(value))
        if !enabled { n.set("disabled", .bool(true)) }
        return n
    }

    var placeholder: String {
        switch source {
        case .query: return "status"
        case .header: return "x-role"
        case .param: return "id"
        case .body: return "user.type"
        }
    }
}
