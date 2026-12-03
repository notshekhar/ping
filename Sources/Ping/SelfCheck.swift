import Foundation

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
          url: "{{host}}/cart/v3/page?expand=true"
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

        """
        do {
            try fm.createDirectory(at: root.appendingPathComponent("cart"), withIntermediateDirectories: true)
            try fm.createDirectory(at: root.appendingPathComponent("users"), withIntermediateDirectories: true)
            try "info:\n  name: CI Collection\n".write(to: root.appendingPathComponent("ping.yml"), atomically: true, encoding: .utf8)
            try requestYAML.write(to: root.appendingPathComponent("cart/get-cart-page-v3.yml"), atomically: true, encoding: .utf8)
            try requestYAML.replacingOccurrences(of: "get cart page v3", with: "create price list")
                .replacingOccurrences(of: "/cart/v3/page", with: "/prices")
                .write(to: root.appendingPathComponent("users/create-price-list.yml"), atomically: true, encoding: .utf8)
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
        check("loads 2 requests", requests.count == 2, "got \(requests.count)")
        let cart = requests.first { $0.name == "get cart page v3" }
        check("parses name / method / url", cart?.method.uppercased() == "GET" && cart?.url.contains("{{host}}") == true)

        if let cart {
            let original = (try? String(contentsOf: cart.fileURL, encoding: .utf8)) ?? ""
            check("re-saves byte-for-byte", cart.serialize() == original, "serialized text differs")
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
