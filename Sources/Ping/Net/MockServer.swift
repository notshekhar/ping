import Foundation
import Network
import Observation

/// A local HTTP server that answers for a collection: every request file becomes a route
/// (`GET /users/:id`), and its saved examples become the responses.
///
/// Picking a response, in order:
/// 1. the example named by an `x-ping-example` header or `__example` query parameter,
/// 2. the example whose `when` rules all match (most rules wins),
/// 3. the default example, else the first one without rules,
/// 4. the last real response Ping recorded for that request (History),
/// 5. the real API, when "Forward unmatched" is on.
@Observable
final class MockServer {
    enum Source: String { case example, recorded, proxy, notFound, noExample, preflight, error }

    struct LogEntry: Identifiable {
        let id = UUID()
        let date: Date
        let method: String
        let path: String
        let query: String
        let status: Int
        let duration: TimeInterval
        let source: Source
        let route: String?
        let requestFile: URL?
        let example: String?
        let requestHeaders: [(String, String)]
        let requestBody: String
        let responseHeaders: [(String, String)]
        let responseBody: String
    }

    struct Route {
        let request: PingRequest
        let method: String
        let segments: [Segment]
        let display: String
        enum Segment { case literal(String), param(String) }
    }

    let collection: PingCollection
    private(set) var isRunning = false
    private(set) var startError: String?
    var log: [LogEntry] = []
    var hits = 0

    // Settings, persisted per collection.
    var port: Int { didSet { save("port", String(port)) } }
    var cors: Bool { didSet { save("cors", cors ? "1" : "0") } }
    var lan: Bool { didSet { save("lan", lan ? "1" : "0") } }
    var delayMs: Int { didSet { save("delay", String(delayMs)) } }
    /// Send Ping's own requests for this collection to the mock instead of the real host.
    var routeApp: Bool { didSet { save("routeApp", routeApp ? "1" : "0") } }
    var proxyUnmatched: Bool { didSet { save("proxy", proxyUnmatched ? "1" : "0") } }
    /// Where unmatched requests go; may use `{{vars}}` (resolved against the selected environment).
    var proxyTarget: String { didSet { save("proxyTarget", proxyTarget) } }

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private let queue = DispatchQueue(label: "ping.mock", qos: .userInitiated)
    /// Last real response per request file, read from history.
    @ObservationIgnored var recorded: (URL) -> HistoryEntry? = { _ in nil }

    init(collection: PingCollection) {
        self.collection = collection
        let k = "mock." + collection.root.path + "."
        let st = Store.shared
        port = Int(st.string(k + "port") ?? "") ?? 4010
        cors = st.string(k + "cors").map { $0 == "1" } ?? true
        lan = st.string(k + "lan") == "1"
        delayMs = Int(st.string(k + "delay") ?? "") ?? 0
        routeApp = st.string(k + "routeApp") == "1"
        proxyUnmatched = st.string(k + "proxy") == "1"
        proxyTarget = st.string(k + "proxyTarget") ?? ""
    }

    private func save(_ key: String, _ value: String) { Store.shared.set("mock." + collection.root.path + "." + key, value) }

    var baseURL: String { "http://\(lan ? (Self.lanAddress ?? "127.0.0.1") : "127.0.0.1"):\(port)" }
    var localURL: String { "http://127.0.0.1:\(port)" }

    // MARK: Lifecycle

    func start() {
        stop()
        startError = nil
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0 else {
            startError = "Pick a port between 1 and 65535."
            return
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if !lan { params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort) }
        do {
            let l = lan ? try NWListener(using: params, on: nwPort) : try NWListener(using: params)
            l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            l.stateUpdateHandler = { [weak self] st in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch st {
                    case .ready: self.isRunning = true
                    case .failed(let e):
                        self.isRunning = false
                        self.startError = Self.describe(e, port: self.port)
                        self.listener?.cancel(); self.listener = nil
                    case .cancelled: self.isRunning = false
                    default: break
                    }
                }
            }
            listener = l
            l.start(queue: queue)
        } catch {
            startError = Self.describe(error, port: port)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private static func describe(_ e: Error, port: Int) -> String {
        if case NWError.posix(let code) = e, code == .EADDRINUSE { return "Port \(port) is already in use. Pick another one." }
        return e.localizedDescription
    }

    // MARK: Connections

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        receive(conn, buffer: Data())
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { conn.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if let req = IncomingRequest.parse(buf) {
                self.handle(req, on: conn)
            } else if done || error != nil || buf.count > 64 << 20 {
                conn.cancel()
            } else {
                self.receive(conn, buffer: buf)
            }
        }
    }

    private func handle(_ req: IncomingRequest, on conn: NWConnection) {
        let started = Date()
        DispatchQueue.main.async {
            self.respond(to: req) { out in
                let wait = Double(self.delayMs + out.delayMs) / 1000
                self.queue.asyncAfter(deadline: .now() + max(0, wait)) {
                    var headers = out.headers
                    if self.cors {
                        headers.removeAll { $0.0.lowercased().hasPrefix("access-control-") }
                        headers += [("Access-Control-Allow-Origin", req.header("origin") ?? "*"),
                                    ("Access-Control-Allow-Credentials", "true"),
                                    ("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS, HEAD"),
                                    ("Access-Control-Allow-Headers", req.header("access-control-request-headers") ?? "*"),
                                    ("Access-Control-Expose-Headers", "*")]
                    }
                    headers.append(("X-Ping-Mock", out.source.rawValue + (out.example.map { "; example=\($0)" } ?? "")))
                    let body = req.method == "HEAD" ? Data() : out.body
                    if let ev = out.events, req.method != "HEAD" {
                        conn.send(content: Self.encodeHead(status: out.status, headers: headers), completion: .contentProcessed { _ in })
                        self.sendEvents(ev, index: 0, on: conn)
                    } else {
                        conn.send(content: Self.encode(status: out.status, headers: headers, body: body), completion: .contentProcessed { _ in
                            conn.cancel()
                        })
                    }
                    let entry = LogEntry(
                        date: started, method: req.method, path: req.path, query: req.query, status: out.status,
                        duration: Date().timeIntervalSince(started), source: out.source, route: out.route,
                        requestFile: out.requestFile, example: out.example,
                        requestHeaders: req.headers, requestBody: String(decoding: req.body.prefix(64 << 10), as: UTF8.self),
                        responseHeaders: headers, responseBody: String(decoding: out.body.prefix(256 << 10), as: UTF8.self))
                    DispatchQueue.main.async {
                        self.hits += 1
                        self.log.insert(entry, at: 0)
                        if self.log.count > 500 { self.log.removeLast(self.log.count - 500) }
                    }
                }
            }
        }
    }

    /// Streams SSE events with the example's interval; stops when the client goes away.
    private func sendEvents(_ ev: (blocks: [String], ctx: MockTemplate.Context, intervalMs: Int, loop: Bool), index: Int, on conn: NWConnection) {
        guard !ev.blocks.isEmpty, isRunning || listener != nil else { conn.cancel(); return }
        if index >= ev.blocks.count && !ev.loop { conn.cancel(); return }
        let i = index % ev.blocks.count
        DispatchQueue.main.async {
            let text = MockTemplate.render(ev.blocks[i], ev.ctx)
            self.queue.async {
                conn.send(content: Data(text.utf8), completion: .contentProcessed { [weak self] error in
                    guard let self, error == nil else { conn.cancel(); return }
                    if index + 1 >= ev.blocks.count && !ev.loop { conn.cancel(); return }
                    self.queue.asyncAfter(deadline: .now() + Double(ev.intervalMs) / 1000) {
                        self.sendEvents(ev, index: index + 1, on: conn)
                    }
                })
            }
        }
    }

    static func encodeHead(status: Int, headers: [(String, String)]) -> Data {
        var head = "HTTP/1.1 \(status) \(HTTPRunner.reason(status))\r\n"
        for (k, v) in headers where !["content-length", "connection", "transfer-encoding"].contains(k.lowercased()) { head += "\(k): \(v)\r\n" }
        head += "Connection: close\r\n\r\n"
        return Data(head.utf8)
    }

    static func encode(status: Int, headers: [(String, String)], body: Data) -> Data {
        var head = "HTTP/1.1 \(status) \(HTTPRunner.reason(status))\r\n"
        var hs = headers.filter { !["content-length", "connection", "transfer-encoding"].contains($0.0.lowercased()) }
        hs += [("Content-Length", String(body.count)), ("Connection", "close")]
        for (k, v) in hs { head += "\(k): \(v)\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }

    // MARK: Routing

    struct Outgoing {
        var status: Int
        var headers: [(String, String)]
        var body: Data
        var source: Source
        var route: String? = nil
        var requestFile: URL? = nil
        var example: String? = nil
        var delayMs = 0
        /// SSE: event templates sent one by one.
        var events: (blocks: [String], ctx: MockTemplate.Context, intervalMs: Int, loop: Bool)? = nil
    }

    /// All routes, most specific first. Built from the live (possibly unsaved) requests.
    func routes() -> [Route] {
        var out: [Route] = []
        func walk(_ nodes: [TreeNode]) {
            for n in nodes {
                if let r = n.request, r.type == "http" {
                    let segs = Self.segments(fromTemplate: r.url)
                    let display = "/" + segs.map { s -> String in
                        if case .param(let p) = s { return ":" + p }
                        if case .literal(let l) = s { return l }
                        return ""
                    }.joined(separator: "/")
                    out.append(Route(request: r, method: r.method.uppercased(), segments: segs, display: display))
                } else { walk(n.children ?? []) }
            }
        }
        walk(collection.nodes)
        return out
    }

    /// `{{host}}/users/:id?x=1` → [users, :id]. The scheme/host (or a leading `{{var}}`) is dropped.
    static func segments(fromTemplate url: String) -> [Route.Segment] {
        var s = url.trimmingCharacters(in: .whitespaces)
        if let q = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<q]) }
        if let r = s.range(of: "://") {
            let rest = s[r.upperBound...]
            s = rest.firstIndex(of: "/").map { String(rest[$0...]) } ?? ""
        } else if s.hasPrefix("{{"), let end = s.range(of: "}}") {
            s = String(s[end.upperBound...])
        } else if !s.hasPrefix("/"), let slash = s.firstIndex(of: "/") {
            s = String(s[slash...]) // host without a scheme
        }
        return s.split(separator: "/").map(String.init).map { seg in
            if seg.hasPrefix(":") { return .param(String(seg.dropFirst())) }
            if seg.hasPrefix("{{") && seg.hasSuffix("}}") {
                return .param(String(seg.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces))
            }
            if seg.contains("{{") { return .param("*") }
            return .literal(seg)
        }
    }

    /// Matches a path against a route, returning path params. Leading incoming segments may be skipped
    /// (a base path like `/api` that lives in the host variable).
    static func match(_ route: Route, path: [String]) -> (params: [String: String], score: Int)? {
        guard path.count >= route.segments.count, path.count - route.segments.count <= 3 else { return nil }
        let skip = path.count - route.segments.count
        var params: [String: String] = [:]
        var score = 0
        for (seg, part) in zip(route.segments, path.dropFirst(skip)) {
            switch seg {
            case .literal(let l):
                guard l.caseInsensitiveCompare(part) == .orderedSame else { return nil }
                score += 10
            case .param(let p):
                params[p] = part.removingPercentEncoding ?? part
                score += 1
            }
        }
        return (params, score * 4 - skip)
    }

    func respond(to req: IncomingRequest, done: @escaping (Outgoing) -> Void) {
        if req.method == "OPTIONS", cors, req.header("access-control-request-method") != nil {
            return done(Outgoing(status: 204, headers: [], body: Data(), source: .preflight))
        }
        let parts = req.path.split(separator: "/").map(String.init)
        let candidates = routes().compactMap { r in Self.match(r, path: parts).map { (r, $0.params, $0.score) } }
            .sorted { $0.2 > $1.2 }
        let sameMethod = candidates.filter { $0.0.method == req.method || (req.method == "HEAD" && $0.0.method == "GET") }

        guard let (route, params, _) = sameMethod.first else {
            if proxyUnmatched, let target = resolvedProxyTarget() { return proxy(req, to: target, route: nil, file: nil, done: done) }
            if !candidates.isEmpty {
                let allowed = Set(candidates.map(\.0.method)).sorted().joined(separator: ", ")
                return done(json(405, ["error": "Method not allowed", "allowed": allowed, "path": req.path], source: .notFound)
                    .with { $0.headers.append(("Allow", allowed)) })
            }
            return done(json(404, ["error": "No request in “\(collection.name)” matches \(req.method) \(req.path)",
                                   "hint": "Ping serves every request file as a route, e.g. GET /users/:id"], source: .notFound))
        }
        let label = "\(route.method) \(route.display)"
        let ctx = MockTemplate.Context(request: req, params: params, resolver: VariableResolver(request: route.request, collection: collection))

        if let ex = pick(route.request.examples, for: req, params: params) {
            var headers = ex.headers.filter { $0.enabled && !$0.key.isEmpty }.map { ($0.key, MockTemplate.render($0.value, ctx)) }
            if !headers.contains(where: { $0.0.lowercased() == "content-type" }) { headers.append(("Content-Type", ex.contentType)) }
            if ex.bodyType == "sse" {
                headers.removeAll { $0.0.lowercased() == "content-type" }
                headers += [("Content-Type", "text/event-stream"), ("Cache-Control", "no-cache")]
                let blocks = MockExample.eventBlocks(ex.body)
                var out = Outgoing(status: ex.status, headers: headers, body: Data("\(blocks.count) events\(ex.loop ? ", looping" : "")".utf8),
                                   source: .example, route: label, requestFile: route.request.fileURL, example: ex.name, delayMs: ex.delayMs)
                out.events = (blocks, ctx, max(0, ex.intervalMs), ex.loop)
                return done(out)
            }
            let body = MockTemplate.render(ex.body, ctx)
            return done(Outgoing(status: ex.status, headers: headers, body: Data(body.utf8), source: .example,
                                 route: label, requestFile: route.request.fileURL, example: ex.name, delayMs: ex.delayMs))
        }
        if let h = recorded(route.request.fileURL), let status = h.status {
            return done(Outgoing(status: status, headers: [("Content-Type", h.contentType.isEmpty ? "application/json" : h.contentType)],
                                 body: Data((h.responsePreview ?? "").utf8), source: .recorded, route: label,
                                 requestFile: route.request.fileURL, example: "last response · " + Format.relative(h.date)))
        }
        if proxyUnmatched, let target = resolvedProxyTarget() {
            return proxy(req, to: target, route: label, file: route.request.fileURL, done: done)
        }
        var out = json(501, ["error": "“\(route.request.name)” has no examples yet",
                             "hint": "Send it once in Ping, or add an example in its Mock tab"], source: .noExample)
        out.route = label; out.requestFile = route.request.fileURL
        done(out)
    }

    /// Which example answers this call.
    func pick(_ examples: [MockExample], for req: IncomingRequest, params: [String: String]) -> MockExample? {
        guard !examples.isEmpty else { return nil }
        if let want = req.header("x-ping-example") ?? req.queryItems["__example"] {
            if let e = examples.first(where: { $0.name.caseInsensitiveCompare(want) == .orderedSame }) { return e }
            if let i = Int(want), examples.indices.contains(i - 1) { return examples[i - 1] }
        }
        let json = req.jsonBody
        let matching = examples.compactMap { ex -> (MockExample, Int)? in
            let rules = ex.rules.filter(\.enabled)
            guard !rules.isEmpty else { return nil }
            for r in rules {
                let actual: String?
                switch r.source {
                case .query: actual = req.queryItems[r.name]
                case .header: actual = req.header(r.name)
                case .param: actual = params[r.name]
                case .body: actual = json.flatMap { MockTemplate.lookup(r.name, in: $0) }
                }
                guard Self.ruleMatches(actual, r.value) else { return nil }
            }
            return (ex, rules.count)
        }
        if let best = matching.max(by: { $0.1 < $1.1 }) { return best.0 }
        return examples.first(where: \.isDefault) ?? examples.first { $0.rules.filter(\.enabled).isEmpty } ?? nil
    }

    /// `value` may be `*` (present), `!` (absent), `/regex/`, or a literal (case-insensitive).
    static func ruleMatches(_ actual: String?, _ expected: String) -> Bool {
        let e = expected.trimmingCharacters(in: .whitespaces)
        switch e {
        case "*": return actual != nil
        case "!": return actual == nil
        default:
            guard let a = actual else { return false }
            if e.count > 2, e.hasPrefix("/"), e.hasSuffix("/") {
                return a.range(of: String(e.dropFirst().dropLast()), options: .regularExpression) != nil
            }
            return a.caseInsensitiveCompare(e) == .orderedSame
        }
    }

    private func json(_ status: Int, _ obj: [String: String], source: Source) -> Outgoing {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return Outgoing(status: status, headers: [("Content-Type", "application/json")], body: data, source: source)
    }

    // MARK: Proxy

    func resolvedProxyTarget() -> URL? {
        var t = proxyTarget.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let scratch = PingRequest(fileURL: collection.root.appendingPathComponent(".ping-mock.yml"), text: "")
        t = VariableResolver(request: scratch, collection: collection).interpolate(t)
        if !t.contains("://") { t = "https://" + t }
        guard let u = URL(string: t), u.host != nil, !(u.host == "127.0.0.1" && u.port == port) else { return nil }
        return u
    }

    private func proxy(_ req: IncomingRequest, to base: URL, route: String?, file: URL?, done: @escaping (Outgoing) -> Void) {
        var s = base.absoluteString
        if s.hasSuffix("/") { s.removeLast() }
        s += req.path + (req.query.isEmpty ? "" : "?" + req.query)
        guard let url = URL(string: s) else { return done(json(502, ["error": "Bad proxy URL \(s)"], source: .error)) }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 60)
        r.httpMethod = req.method
        let hop: Set<String> = ["host", "connection", "content-length", "accept-encoding", "origin", "referer"]
        for (k, v) in req.headers where !hop.contains(k.lowercased()) { r.addValue(v, forHTTPHeaderField: k) }
        if !req.body.isEmpty { r.httpBody = req.body }
        URLSession.shared.dataTask(with: r) { data, resp, error in
            DispatchQueue.main.async {
                guard let http = resp as? HTTPURLResponse else {
                    return done(self.json(502, ["error": "Proxy to \(base.absoluteString) failed",
                                                "detail": error?.localizedDescription ?? "no response"], source: .error))
                }
                let skip: Set<String> = ["content-length", "content-encoding", "transfer-encoding", "connection"]
                let headers = http.allHeaderFields.compactMap { k, v -> (String, String)? in
                    guard let k = k as? String, !skip.contains(k.lowercased()) else { return nil }
                    return (k, "\(v)")
                }
                done(Outgoing(status: http.statusCode, headers: headers, body: data ?? Data(), source: .proxy,
                              route: route, requestFile: file, example: base.host))
            }
        }.resume()
    }

    // MARK: Ping → mock

    /// Points a prepared request at this server, keeping its path and query.
    func rewrite(_ url: URL) -> URL? {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        c.scheme = "http"; c.host = "127.0.0.1"; c.port = port
        return c.url
    }

    /// The URL to call this request on the mock (for "Copy mock URL").
    func mockURL(for r: PingRequest) -> String {
        let segs = Self.segments(fromTemplate: r.url).map { s -> String in
            switch s { case .literal(let l): return l; case .param(let p): return p == "*" ? "x" : ":" + p }
        }
        let query = r.url.split(separator: "?", maxSplits: 1).dropFirst().first.map { "?" + $0 } ?? ""
        return localURL + "/" + segs.joined(separator: "/") + query
    }

    static var lanAddress: String? {
        var addr: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let i = p.pointee
            guard i.ifa_addr.pointee.sa_family == UInt8(AF_INET), String(cString: i.ifa_name).hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(i.ifa_addr, socklen_t(i.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                addr = String(cString: host)
                break
            }
        }
        return addr
    }
}

extension MockServer.Outgoing {
    func with(_ f: (inout Self) -> Void) -> Self { var c = self; f(&c); return c }
}

// MARK: - HTTP parsing

struct IncomingRequest {
    var method: String
    var path: String
    var query: String
    var headers: [(String, String)]
    var body: Data

    func header(_ name: String) -> String? { headers.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1 }

    var queryItems: [String: String] {
        var out: [String: String] = [:]
        for item in URLComponents(string: "/?" + query)?.queryItems ?? [] where out[item.name] == nil { out[item.name] = item.value ?? "" }
        return out
    }

    var jsonBody: Any? { body.isEmpty ? nil : try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) }

    /// Returns nil until the whole request (headers + Content-Length body) has arrived.
    static func parse(_ data: Data) -> IncomingRequest? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return IncomingRequest(method: "GET", path: "/", query: "", headers: [], body: Data()) }
        var headers: [(String, String)] = []
        for l in lines {
            guard let colon = l.firstIndex(of: ":") else { continue }
            headers.append((String(l[..<colon]).trimmingCharacters(in: .whitespaces),
                            String(l[l.index(after: colon)...]).trimmingCharacters(in: .whitespaces)))
        }
        let length = Int(headers.first { $0.0.lowercased() == "content-length" }?.1 ?? "") ?? 0
        let bodyStart = end.upperBound
        guard data.count - bodyStart >= length else { return nil }
        let target = String(first[1])
        let (path, query): (String, String) = {
            let t = target.hasPrefix("http") ? (URL(string: target).map { $0.path + ($0.query.map { "?" + $0 } ?? "") } ?? target) : target
            let p = t.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            return (String(p[0]).isEmpty ? "/" : String(p[0]), p.count > 1 ? String(p[1]) : "")
        }()
        return IncomingRequest(method: String(first[0]).uppercased(), path: path, query: query, headers: headers,
                               body: data.subdata(in: bodyStart..<(bodyStart + length)))
    }
}

// MARK: - Templating

/// `{{request.params.id}}`, `{{request.query.page}}`, `{{request.body.user.name}}`, `{{$randomEmail}}`, `{{env var}}`…
enum MockTemplate {
    struct Context {
        let request: IncomingRequest
        let params: [String: String]
        let resolver: VariableResolver?
    }

    private static let token = try! NSRegularExpression(pattern: #"\{\{\s*([^{}]+?)\s*\}\}"#)

    static func render(_ s: String, _ ctx: Context) -> String {
        guard s.contains("{{") else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        let json = ctx.request.jsonBody
        for m in token.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let name = ns.substring(with: m.range(at: 1))
            out += value(name, ctx, json: json) ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    static func value(_ raw: String, _ ctx: Context, json: Any?) -> String? {
        var name = raw
        if name.hasPrefix("request.") { name.removeFirst("request.".count) }
        let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
        switch parts.first {
        case "params" where parts.count == 2: return ctx.params[parts[1]]
        case "query" where parts.count == 2: return ctx.request.queryItems[parts[1]]
        case "headers" where parts.count == 2: return ctx.request.header(parts[1])
        case "body":
            if parts.count == 1 { return String(decoding: ctx.request.body, as: UTF8.self) }
            return json.flatMap { lookup(parts[1], in: $0) }
        case "method" where raw.hasPrefix("request."): return ctx.request.method
        case "path" where raw.hasPrefix("request."): return ctx.request.path
        default: break
        }
        if raw.hasPrefix("$") { return Fake.value(String(raw.dropFirst())) }
        return ctx.resolver?.lookup(raw)
    }

    /// `user.tags.0.name` inside parsed JSON. Objects/arrays come back as JSON text.
    static func lookup(_ path: String, in json: Any) -> String? {
        var cur: Any = json
        for key in path.split(separator: ".").map(String.init) {
            if let d = cur as? [String: Any], let v = d[key] { cur = v }
            else if let a = cur as? [Any], let i = Int(key), a.indices.contains(i) { cur = a[i] }
            else { return nil }
        }
        switch cur {
        case let s as String: return s
        case is NSNull: return "null"
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        default:
            return (try? JSONSerialization.data(withJSONObject: cur, options: [.fragmentsAllowed, .sortedKeys]))
                .map { String(decoding: $0, as: UTF8.self) }
        }
    }
}

/// Postman-style dynamic values: `{{$randomEmail}}`, `{{$randomInt}}`, `{{$timestamp}}`…
enum Fake {
    static let names: [String] = [
        "uuid", "randomUUID", "guid", "timestamp", "isoTimestamp", "randomInt", "randomFloat", "randomBoolean",
        "randomFirstName", "randomLastName", "randomFullName", "randomUserName", "randomEmail", "randomPhoneNumber",
        "randomCity", "randomCountry", "randomStreetAddress", "randomCompanyName", "randomJobTitle", "randomWord",
        "randomWords", "randomLoremSentence", "randomPrice", "randomCurrencyCode", "randomColor", "randomHexColor",
        "randomDateRecent", "randomDateFuture", "randomAvatarImage", "randomUrl", "randomIP", "randomAlphaNumeric",
    ]

    private static let first = ["Aarav", "Maya", "Liam", "Zoe", "Noah", "Isha", "Ethan", "Ava", "Kabir", "Mia", "Leo", "Sara", "Arjun", "Emma", "Ravi", "Nora"]
    private static let last = ["Sharma", "Smith", "Tanaka", "Garcia", "Patel", "Müller", "Kim", "Rossi", "Singh", "Brown", "Silva", "Khan", "Lee", "Dubois"]
    private static let cities = ["Bengaluru", "Lisbon", "Tokyo", "Austin", "Berlin", "Toronto", "Delhi", "Seoul", "Paris", "Nairobi", "Sydney", "Mumbai"]
    private static let countries = ["India", "Portugal", "Japan", "United States", "Germany", "Canada", "South Korea", "France", "Kenya", "Australia"]
    private static let companies = ["Acme", "Globex", "Initech", "Umbrella", "Hooli", "Stark Industries", "Wayne Enterprises", "Pied Piper"]
    private static let jobs = ["Engineer", "Designer", "Product Manager", "Analyst", "Support Lead", "Data Scientist", "Founder"]
    private static let words = ["lorem", "ipsum", "dolor", "sit", "amet", "pixel", "orbit", "maple", "harbor", "velvet", "ember", "quartz", "delta", "nova"]
    private static let iso = ISO8601DateFormatter()

    static func value(_ name: String) -> String? {
        switch name {
        case "uuid", "randomUUID", "guid": return UUID().uuidString.lowercased()
        case "timestamp": return String(Int(Date().timeIntervalSince1970))
        case "isoTimestamp": return iso.string(from: Date())
        case "randomInt": return String(Int.random(in: 0...1000))
        case "randomFloat": return String(format: "%.2f", Double.random(in: 0...1000))
        case "randomBoolean": return Bool.random() ? "true" : "false"
        case "randomFirstName": return first.randomElement()!
        case "randomLastName": return last.randomElement()!
        case "randomFullName": return first.randomElement()! + " " + last.randomElement()!
        case "randomUserName": return first.randomElement()!.lowercased() + String(Int.random(in: 10...99))
        case "randomEmail":
            return "\(first.randomElement()!.lowercased()).\(last.randomElement()!.lowercased().folding(options: .diacriticInsensitive, locale: nil))@example.com"
        case "randomPhoneNumber": return "+1-\(Int.random(in: 200...999))-\(Int.random(in: 200...999))-\(Int.random(in: 1000...9999))"
        case "randomCity": return cities.randomElement()!
        case "randomCountry": return countries.randomElement()!
        case "randomStreetAddress": return "\(Int.random(in: 1...999)) \(words.randomElement()!.capitalized) Street"
        case "randomCompanyName": return companies.randomElement()!
        case "randomJobTitle": return jobs.randomElement()!
        case "randomWord": return words.randomElement()!
        case "randomWords": return (0..<3).map { _ in words.randomElement()! }.joined(separator: " ")
        case "randomLoremSentence": return (0..<8).map { _ in words.randomElement()! }.joined(separator: " ").capitalized(firstOnly: true) + "."
        case "randomPrice": return String(format: "%.2f", Double.random(in: 1...999))
        case "randomCurrencyCode": return ["USD", "EUR", "INR", "JPY", "GBP"].randomElement()!
        case "randomColor": return ["red", "green", "blue", "teal", "amber", "violet"].randomElement()!
        case "randomHexColor": return String(format: "#%06x", Int.random(in: 0...0xFFFFFF))
        case "randomDateRecent": return iso.string(from: Date().addingTimeInterval(-Double.random(in: 0...30 * 86400)))
        case "randomDateFuture": return iso.string(from: Date().addingTimeInterval(Double.random(in: 0...365 * 86400)))
        case "randomAvatarImage": return "https://i.pravatar.cc/150?u=\(Int.random(in: 1...9999))"
        case "randomUrl": return "https://\(words.randomElement()!).example.com"
        case "randomIP": return (0..<4).map { _ in String(Int.random(in: 1...254)) }.joined(separator: ".")
        case "randomAlphaNumeric": return String((0..<8).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
        default: return nil
        }
    }
}

private extension String {
    func capitalized(firstOnly: Bool) -> String { prefix(1).uppercased() + dropFirst() }
}
