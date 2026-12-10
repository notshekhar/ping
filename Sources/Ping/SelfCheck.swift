import AppKit
import Foundation
import SwiftUI

/// `Ping --ci`: headless checks CI runs on every push. Exits non-zero when any check fails.
/// Covers loading a collection, format-preserving saves, the sidebar filter, ⌘P search,
/// the QuickJS scripting engine and code export — no network needed.
@MainActor
enum SelfCheck {
    private static var failures = 0

    private static func check(_ name: String, _ ok: @autoclosure () -> Bool, _ detail: @autoclosure () -> String = "") {
        if ok() {
            print("  ✓ \(name)")
        } else {
            failures += 1
            let d = detail()
            print("  ✗ \(name)\(d.isEmpty ? "" : " — \(d)")")
        }
    }

    private static func checkWatching(_ c: PingCollection, root: URL) {
        print("file watching")
        c.startWatching()
        defer { c.stopWatching() }
        func waitFor(_ condition: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(5)
            while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            return condition()
        }
        func request(_ rel: String) -> PingRequest? { c.node(for: root.appendingPathComponent(rel))?.request }
        func write(_ text: String, _ rel: String) { try? text.write(to: root.appendingPathComponent(rel), atomically: true, encoding: .utf8) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        write("info:\n  name: watched one\n  seq: 1\nhttp:\n  method: GET\n  url: https://example.com/one\n", "users/watched.yml")
        check("new file appears", waitFor { request("users/watched.yml")?.name == "watched one" })

        let watched = request("users/watched.yml")
        write("info:\n  name: watched two\n  seq: 1\nhttp:\n  method: POST\n  url: https://example.com/two\n", "users/watched.yml")
        check("external edit updates the open request in place",
              waitFor { watched?.url == "https://example.com/two" } && request("users/watched.yml") === watched
                && watched?.method == "post" && c.node(for: root.appendingPathComponent("users/watched.yml"))?.name == "watched two"
                && watched?.isDirty == false)

        watched?.url = "https://example.com/unsaved"
        write("info:\n  name: watched three\n  seq: 1\nhttp:\n  method: GET\n  url: https://example.com/three\n", "users/watched.yml")
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        check("unsaved edits are not overwritten", watched?.url == "https://example.com/unsaved")

        try? FileManager.default.createDirectory(at: root.appendingPathComponent("environments"), withIntermediateDirectories: true)
        write("name: stage\nvariables:\n  - name: host\n    value: a\n", "environments/stage.yml")
        check("new environment appears", waitFor { c.environments.first { $0.name == "stage" }?.vars.first?.value == "a" })
        let env = c.environments.first { $0.name == "stage" }
        write("name: stage\nvariables:\n  - name: host\n    value: b\n", "environments/stage.yml")
        check("environment edit is picked up", waitFor { env?.vars.first?.value == "b" })

        write("not a request: true\n", "users/ignored.yml")
        try? "x".write(to: root.appendingPathComponent("users/notes.txt"), atomically: true, encoding: .utf8)
        try? FileManager.default.trashItem(at: root.appendingPathComponent("users/watched.yml"), resultingItemURL: nil)
        check("deleted file disappears", waitFor { request("users/watched.yml") == nil })
        check("non-request YAML stays out of the tree", request("users/ignored.yml") == nil)
    }

    /// Starts a real mock server for the fixture collection and calls it over HTTP.
    private static func checkMock(_ c: PingCollection, requests: [PingRequest]) {
        print("mock server")
        let m = MockServer(collection: c)
        m.port = Int.random(in: 41000...48000)
        m.start()
        let until = Date().addingTimeInterval(3)
        while !m.isRunning && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        check("starts on port \(m.port)", m.isRunning, m.startError ?? "")
        guard m.isRunning else { return }
        defer { m.stop() }

        func call(_ method: String, _ path: String, headers: [String: String] = [:]) -> (Int, String, [AnyHashable: Any]) {
            var r = URLRequest(url: URL(string: m.localURL + path)!)
            r.httpMethod = method
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            var out: (Int, String, [AnyHashable: Any])?
            URLSession.shared.dataTask(with: r) { d, resp, _ in
                let h = resp as? HTTPURLResponse
                out = (h?.statusCode ?? 0, d.map { String(decoding: $0, as: UTF8.self) } ?? "", h?.allHeaderFields ?? [:])
            }.resume()
            let deadline = Date().addingTimeInterval(5)
            while out == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
            return out ?? (0, "timeout", [:])
        }

        let ok = call("GET", "/cart/abc/page?page=2")
        check("route + params + query templating", ok.0 == 200 && ok.1.contains(#""cart": "abc""#) && ok.1.contains(#""page": "2""#), "\(ok.0) \(ok.1)")
        check("fake data ({{$uuid}})", !ok.1.contains("{{$uuid}}"))
        let rule = call("GET", "/cart/abc/page?page=99")
        check("“when” rule picks the matching example", rule.0 == 404 && rule.1.contains("empty"), "\(rule.0)")
        let forced = call("GET", "/cart/abc/page", headers: ["x-ping-example": "Empty"])
        check("x-ping-example header picks by name", forced.0 == 404, "\(forced.0)")
        check("base path prefix is tolerated", call("GET", "/api/v1/cart/abc/page").0 == 200)
        check("wrong method → 405", call("POST", "/cart/abc/page").0 == 405)
        check("unknown route → 404", call("GET", "/nope").0 == 404)
        let pre = call("OPTIONS", "/cart/abc/page", headers: ["Origin": "http://localhost:3000", "Access-Control-Request-Method": "GET"])
        check("CORS preflight", pre.0 == 204 && (pre.2["Access-Control-Allow-Origin"] as? String) == "http://localhost:3000", "\(pre.0)")
        check("logs every call", m.log.count >= 7, "\(m.log.count)")
        var plain: HTTPResponse?
        Task { @MainActor in plain = await HTTPRunner.send(.init(request: URLRequest(url: URL(string: m.localURL + "/cart/xyz/page")!))) }
        let d0 = Date().addingTimeInterval(5)
        while plain == nil && Date() < d0 { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        check("Ping's HTTP client gets full bodies", plain?.status == 200 && plain?.bodyString.contains("xyz") == true
              && plain?.headers.contains { $0.0.lowercased() == "x-ping-mock" } == true, "\(plain?.status ?? 0) \(plain?.error ?? "")")

        // SSE: Ping's streaming client against the mock's event stream.
        var stream: EventStream?
        var streamed: HTTPResponse?
        var feed = URLRequest(url: URL(string: m.localURL + "/feed")!)
        feed.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        Task { @MainActor in streamed = await HTTPRunner.send(.init(request: feed), onStream: { stream = $0 }) }
        let deadline = Date().addingTimeInterval(5)
        while streamed == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let events = stream?.events ?? []
        check("SSE streams 3 events from the mock", events.count == 3 && streamed?.error == nil,
              "\(events.count) events, \(streamed?.error ?? "ok")")
        check("SSE event names, data lines and templating",
              events.first?.event == "tick" && events.dropFirst().first?.data == #"{"n": 2}"# && events.last?.event == "done"
                && events.last?.data.contains("{{") == false)
        check("SSE events arrive spaced out (live)", (events.last?.offset ?? 0) >= 0.03, "\(events.last?.offset ?? 0)s")
        // WebSocket: Ping's client ↔ the mock (handshake, onConnect, reply rules, echo, push from Ping).
        func wait(_ cond: () -> Bool) { let d = Date().addingTimeInterval(5); while !cond() && Date() < d { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) } }
        let ws = SocketSession.websocket(URLRequest(url: URL(string: "ws://127.0.0.1:\(m.port)/chat/lobby")!), socketIO: false)
        wait { ws.isOpen && ws.receivedCount >= 1 }
        check("WebSocket connects through the mock", ws.isOpen, "\(ws.state)")
        check("WebSocket onConnect message (templated)", ws.frames.contains { $0.direction == .received && $0.text.contains(#""room": "lobby""#) })
        ws.send(type: "json", text: #"{"type": "ping", "n": 7}"#)
        wait { ws.receivedCount >= 2 }
        check("WebSocket reply rule with {{message.n}}", ws.frames.contains { $0.direction == .received && $0.text.contains(#""n": 7"#) && $0.text.contains("pong") })
        ws.send(type: "text", text: "hello there")
        wait { ws.receivedCount >= 3 }
        check("WebSocket echo when no rule matches", ws.frames.last { $0.direction == .received }?.text == "hello there")
        m.broadcast("pushed from Ping")
        wait { ws.receivedCount >= 4 }
        check("push from the Mock window reaches clients", ws.frames.last { $0.direction == .received }?.text == "pushed from Ping")
        let big = String(repeating: "x", count: 70_000)
        ws.send(type: "text", text: big)
        wait { ws.receivedCount >= 5 }
        check("large WebSocket frames (64-bit length)", ws.frames.last { $0.direction == .received }?.size == 70_000)
        ws.close()

        // Socket.IO client against the fake server above.
        let sio = SocketSession.websocket(URLRequest(url: URL(string: "http://127.0.0.1:\(m.port)/")!), socketIO: true)
        wait { sio.frames.contains { $0.text.hasPrefix("Socket.IO connected") } }
        check("Socket.IO handshake (Engine.IO open → 40)", sio.frames.contains { $0.text.hasPrefix("Socket.IO connected") },
              sio.frames.map(\.text).joined(separator: " | "))
        sio.send(type: "json", text: #"{"text":"hi"}"#, event: "chat")
        wait { sio.receivedCount >= 1 }
        let ack = sio.frames.last { $0.direction == .received }
        check("Socket.IO emit + receive event", ack?.event == "chat:ack" && ack?.text == #"{"ok":true}"#, "\(ack?.event ?? "-") \(ack?.text ?? "-")")
        check("Socket.IO emit framing", sio.frames.contains { $0.direction == .sent && $0.event == "chat" })
        sio.close()

        // UDP: the mock listens on the same port number.
        let udp = SocketSession.udp(host: "127.0.0.1", port: UInt16(m.port))
        wait { udp.isOpen }
        udp.send(type: "text", text: "PING 1")
        wait { udp.receivedCount >= 1 }
        check("UDP reply rule", udp.frames.contains { $0.direction == .received && $0.text == "PONG PING 1" },
              udp.frames.map(\.text).joined(separator: " | "))
        udp.close()

        let rewritten = m.rewrite(URL(string: "https://api.example.com/v1/cart?x=1")!)?.absoluteString
        check("rewrites Ping requests to the mock", rewritten == "http://127.0.0.1:\(m.port)/v1/cart?x=1", rewritten ?? "nil")
    }

    static func run() -> Int32 {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ping-ci-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        let requestYAML = """
        info:
          name: get cart page v3
          type: http
          seq: 1

        http:
          method: GET
          url: "{{host}}/cart/:cartId/page?expand=true"
          params:
            - name: expand
              value: "true"
              type: query
          headers:
            - name: Accept
              value: application/json

        runtime:
          scripts:
            - type: tests
              code: |-
                test("ok", () => expect(response.status).toBe(200));

        examples:
          - name: Success
            response:
              status: 200
              headers:
                - name: Content-Type
                  value: application/json
              body:
                type: json
                data: |-
                  { "cart": "{{request.params.cartId}}", "page": "{{request.query.page}}", "id": "{{$uuid}}" }
          - name: Empty
            response:
              status: 404
              body:
                type: json
                data: |-
                  { "error": "empty" }
            mock:
              delay: 5
              when:
                - in: query
                  name: page
                  value: "99"

        """
        do {
            try fm.createDirectory(at: root.appendingPathComponent("cart"), withIntermediateDirectories: true)
            try fm.createDirectory(at: root.appendingPathComponent("users"), withIntermediateDirectories: true)
            try "info:\n  name: CI Collection\n".write(to: root.appendingPathComponent("ping.yml"), atomically: true, encoding: .utf8)
            try requestYAML.write(to: root.appendingPathComponent("cart/get-cart-page-v3.yml"), atomically: true, encoding: .utf8)
            try requestYAML.replacingOccurrences(of: "get cart page v3", with: "create price list")
                .replacingOccurrences(of: "/cart/:cartId/page", with: "/prices")
                .write(to: root.appendingPathComponent("users/create-price-list.yml"), atomically: true, encoding: .utf8)
            try fm.createDirectory(at: root.appendingPathComponent("events"), withIntermediateDirectories: true)
            try """
            info:
              name: live feed
              type: http
            http:
              method: GET
              url: "{{host}}/feed"
            examples:
              - name: Ticks
                response:
                  status: 200
                  body:
                    type: sse
                    data: |-
                      event: tick
                      data: {"n": 1}

                      {"n": 2}

                      event: done
                      data: {"id": "{{$uuid}}"}
                mock:
                  interval: 20

            """.write(to: root.appendingPathComponent("events/live-feed.yml"), atomically: true, encoding: .utf8)
            try """
            info:
              name: chat
              type: websocket
            websocket:
              url: "{{host}}/chat/:room"
              messages:
                - name: Ping
                  type: json
                  data: |-
                    {"type": "ping", "n": 7}
            mock:
              onConnect:
                - type: json
                  data: |-
                    {"type": "welcome", "room": "{{request.params.room}}"}
              replies:
                - when: type=ping
                  type: json
                  data: |-
                    {"type": "pong", "n": {{message.n}}}

            """.write(to: root.appendingPathComponent("events/chat.yml"), atomically: true, encoding: .utf8)
            try """
            info:
              name: telemetry
              type: udp
            udp:
              url: udp://127.0.0.1:9000
            mock:
              replies:
                - when: PING
                  type: text
                  data: |-
                    PONG {{message}}

            """.write(to: root.appendingPathComponent("events/telemetry.yml"), atomically: true, encoding: .utf8)
            // A fake Socket.IO v4 server made of mock rules: Engine.IO open, namespace connect, emit → reply.
            try """
            info:
              name: realtime
              type: websocket
            websocket:
              url: "{{host}}/socket.io/"
            mock:
              echo: false
              onConnect:
                - type: text
                  data: |-
                    0{"sid":"engine1","pingInterval":25000,"pingTimeout":20000}
              replies:
                - when: /^40$/
                  type: text
                  data: |-
                    40{"sid":"socket1"}
                - when: /^42/
                  type: text
                  data: |-
                    42["chat:ack",{"ok":true}]

            """.write(to: root.appendingPathComponent("events/realtime.yml"), atomically: true, encoding: .utf8)
        } catch {
            print("could not write fixtures: \(error)")
            return 1
        }

        print("collection")
        guard let c = try? PingCollection(root: root) else {
            print("  ✗ could not open the collection")
            return 1
        }
        c.reload()
        var requests: [PingRequest] = []
        func walk(_ ns: [TreeNode]) { for n in ns { if let r = n.request { requests.append(r) } else { walk(n.children ?? []) } } }
        walk(c.nodes)
        check("loads 6 requests", requests.count == 6, "got \(requests.count)")
        let cart = requests.first { $0.name == "get cart page v3" }
        check("parses name / method / url", cart?.method.uppercased() == "GET" && cart?.url.contains("{{host}}") == true)

        if let cart {
            let original = (try? String(contentsOf: cart.fileURL, encoding: .utf8)) ?? ""
            check("re-saves byte-for-byte", cart.serialize() == original, "serialized text differs")
            let unstable = requests.filter { (try? String(contentsOf: $0.fileURL, encoding: .utf8)) != $0.serialize() }
            check("every request type re-saves byte-for-byte (http, sse, websocket, udp)", unstable.isEmpty,
                  unstable.map(\.fileURL.lastPathComponent).joined(separator: ", "))
            check("is not dirty after load", !cart.isDirty)
        }

        print("filter & search")
        func filtered(_ q: String) -> [String] {
            var names: [String] = []
            func w(_ ns: [TreeNode]) { for n in ns { if let r = n.request { names.append(r.name) } else { w(n.children ?? []) } } }
            w(SidebarView.filtered(c.nodes, q, root: c.root))
            return names
        }
        check("sidebar “cart v3” finds the request", filtered("cart v3") == ["get cart page v3"], "\(filtered("cart v3"))")
        check("sidebar “cart” skips unrelated requests", !filtered("cart").contains("create price list"))
        check("sidebar “users/” matches the folder", filtered("users/") == ["create price list"], "\(filtered("users/"))")
        let hits = QuickSearch.search("cart v3", in: QuickSearch.index([c]))
        check("⌘P “cart v3” ranks the request first", hits.first?.item.relPath == "cart/get-cart-page-v3.yml", "\(hits.first?.item.relPath ?? "none")")

        checkWatching(c, root: root)

        print("image viewer")
        let big = NSImage(size: NSSize(width: 2000, height: 1000), flipped: false) { r in NSColor.systemTeal.setFill(); r.fill(); return true }
        if let tiff = big.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            let host = NSHostingView(rootView: ImageViewer(data: png).frame(width: 400, height: 300))
            host.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            func scrollView(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(scrollView).first }
            var scroll: NSScrollView?
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                scroll = scrollView(host)
                if let s = scroll, abs(s.magnification - 0.2) < 0.01 { break }
            }
            check("large image starts fitted to the pane (20%)", scroll.map { abs($0.magnification - 0.2) < 0.01 } ?? false,
                  scroll.map { "magnification \($0.magnification)" } ?? "no scroll view")
            window.close()
        }

        print("links")
        check("a URL value is a link", LinkDetector.url(from: "https://cdn.example.com/a/b.png?x=1")?.host == "cdn.example.com")
        check("plain text is not a link", LinkDetector.url(from: "hello world") == nil && LinkDetector.url(from: "ftp://x.com/f") == nil)
        let body = "{\n  \"avatar\": \"https://img.example.com/u/42.png\",\n  \"name\": \"Asha\"\n}" as NSString
        let inside = body.range(of: "img.example").location
        check("finds the link under the pointer in text", LinkDetector.link(at: inside, in: body)?.absoluteString == "https://img.example.com/u/42.png",
              LinkDetector.link(at: inside, in: body)?.absoluteString ?? "nil")
        check("no link outside it", LinkDetector.link(at: body.range(of: "Asha").location, in: body) == nil)

        print("scripting")
        let out = ScriptEngine.run([.init(label: "ci", code: """
        test("passes", () => expect(res.status).toBe(200));
        test("fails", () => expect(res.status).toBe(500));
        ping.env.set("token", response.body.data.token);
        """)], input: [
            "env": [:], "runtime": [:], "req": ["url": "", "method": "GET", "headers": [:], "body": ""],
            "res": ["status": 200, "headers": [:], "body": #"{"data":{"token":"abc"}}"#],
        ])
        let tests = (out.state["tests"] as? [[String: Any]]) ?? []
        check("runs tests (1 pass, 1 fail)",
              tests.filter { $0["passed"] as? Bool == true }.count == 1 && tests.count == 2, "\(tests)")
        check("sets env vars", (out.state["envChanges"] as? [String: Any])?["token"] as? String == "abc")
        let loop = ScriptEngine.run([.init(label: "runaway", code: "while (true) {}")], input: [:], timeout: 1)
        check("stops runaway scripts", !loop.errors.isEmpty)

        for t in ["http", "websocket", "udp"] {
            let text = PingRequest.template(name: "New", seq: 1, type: t)
            let r = PingRequest(fileURL: root.appendingPathComponent("new-\(t).yml"), text: text)
            check("new \(t) file opens clean", r.serialize() == text && !r.isDirty && r.type == t, r.serialize())
        }
        checkMock(c, requests: requests)

        print("export")
        var r = URLRequest(url: URL(string: "https://api.example.com/users/42")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(#"{"name":"alice's"}"#.utf8)
        let curl = CodeExport.curl.render(r)
        check("cURL has method, url and body", curl.contains("POST") && curl.contains("https://api.example.com/users/42") && curl.contains("alice"))
        check("every export format renders", CodeExport.allCases.allSatisfy { !$0.render(r).isEmpty })

        print(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")
        return failures == 0 ? 0 : 1
    }
}
