import AppKit
import SwiftUI
import Foundation

@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--ci") { exit(MainActor.assumeIsolated { SelfCheck.run() }) }
        if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
            SelfTest.run(folder: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        if let i = args.firstIndex(of: "--filter"), i + 2 < args.count, let c = try? PingCollection(root: URL(fileURLWithPath: args[i + 1])) {
            c.reload()
            for q in args[(i + 2)...] {
                var names: [String] = []
                func walk(_ ns: [TreeNode]) { for n in ns { if let r = n.request { names.append(r.name) } else { walk(n.children ?? []) } } }
                walk(SidebarView.filtered(c.nodes, q, root: c.root))
                print("“\(q)” → \(names.count): \(names.prefix(5).joined(separator: " | "))")
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--roundtrip"), i + 1 < args.count, let c = try? PingCollection(root: URL(fileURLWithPath: args[i + 1])) {
            c.reload()
            var same = 0, total = 0, withExamples = 0, examplesSame = 0
            func walk(_ ns: [TreeNode]) {
                for n in ns {
                    if let r = n.request, let text = try? String(contentsOf: r.fileURL, encoding: .utf8) {
                        total += 1
                        let ok = r.serialize() == text
                        if ok { same += 1 }
                        if !r.examples.isEmpty {
                            withExamples += 1
                            if ok { examplesSame += 1 } else if args.contains("--show") { print("✗", r.fileURL.path) }
                        }
                    }
                    walk(n.children ?? [])
                }
            }
            walk(c.nodes)
            print("unchanged \(same)/\(total) · with examples \(examplesSame)/\(withExamples)")
            exit(0)
        }
        if args.contains("--copyas-test") {
            var r = URLRequest(url: URL(string: "https://api.example.com/users/42?expand=true")!)
            r.httpMethod = "POST"
            r.setValue("Bearer tok's", forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(#"{"name":"alice"}"#.utf8)
            for k in CodeExport.allCases { print("── \(k.rawValue)\n" + k.render(r)) }
            exit(0)
        }
        if let i = args.firstIndex(of: "--run"), i + 1 < args.count {
            let c = try! PingCollection(root: URL(fileURLWithPath: args[i + 1]))
            c.reload()
            c.selectedEnvironmentName = c.environments.first?.name
            let runner = RunnerState(collection: c, scope: c.root)
            let history = HistoryStore()
            Task { @MainActor in runner.start(history: history) }
            let t0 = Date()
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } while runner.isRunning || runner.startedAt == nil
            for it in runner.items {
                print("  \(it.status)  \(it.request.method.uppercased()) \(it.relPath)  →  \(it.response?.error ?? String(it.response?.status ?? 0))  tests \(it.report?.passed ?? 0)/\(it.report?.tests.count ?? 0)")
            }
            print("passed \(runner.passed) · failed \(runner.failed) · \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            exit(0)
        }
        if let i = args.firstIndex(of: "--scope-roundtrip"), i + 1 < args.count {
            let c = try! PingCollection(root: URL(fileURLWithPath: args[i + 1]))
            c.reload()
            var dirs = [c.root]
            if let e = FileManager.default.enumerator(at: c.root, includingPropertiesForKeys: nil) {
                for case let u as URL in e where u.lastPathComponent == "folder.yml" { dirs.append(u.deletingLastPathComponent()) }
            }
            var same = 0
            for d in dirs {
                let doc = ScopeDocument(dir: d, collection: c)
                let original = (try? String(contentsOf: doc.url, encoding: .utf8)) ?? ""
                if doc.serialize() == original || original.isEmpty { same += 1 } else {
                    if args.contains("--show") && same < 1000 {
                        let a = doc.serialize().components(separatedBy: "\n"), b = original.components(separatedBy: "\n")
                        for (k, (x, y)) in zip(a, b).enumerated() where x != y { print("  L\(k): ping=\(x.debugDescription) file=\(y.debugDescription)"); break }
                        if a.count != b.count { print("  lines: ping \(a.count) vs file \(b.count)") }
                    }
                    print("  differs:", doc.url.path)
                }
            }
            print("scope files unchanged on re-save: \(same)/\(dirs.count)")
            exit(0)
        }
        if let i = args.firstIndex(of: "--convert-scripts"), i + 1 < args.count {
            let dry = args.contains("--dry")
            let r = ScriptMigration.convertCollection(at: URL(fileURLWithPath: args[i + 1]), dryRun: dry)
            print("\(dry ? "[dry run] " : "")files: \(r.filesChanged.count) · scripts: \(r.scriptsChanged) · assertions: \(r.assertionsChanged)")
            for f in r.filesChanged { print("  ", f.path) }
            exit(0)
        }
        if args.contains("--convert-test") {
            for code in [
                "const token = res.body?.data?.token;\nif (token) {\n  bru.setEnvVar(\"userToken\", token);\n}",
                "req.setUrl(bru.interpolate(\"{{host}}/x\") + (a(b)));\nreq.setHeader(\"x\", res.getHeader(\"y\"));",
                "expect(res.status).to.equal(200); test('t', () => expect(res('data.id')).toBe(1)); const xres = 1; obj.res.body;",
            ] { print("---\n" + ScriptMigration.convert(code)) }
            exit(0)
        }
        if let i = args.firstIndex(of: "--render-logos"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            for style in MenuIconStyle.allCases {
                for (name, mode) in [("idle", MenuBarLogo.Mode.idle), ("sending", .sending), ("failed", .failed)] {
                    let img = MenuBarLogo.image(mode, style: style)
                    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4,
                                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 72, height: 72).fill()
                    img.draw(in: NSRect(x: 0, y: 0, width: 72, height: 72))
                    NSGraphicsContext.restoreGraphicsState()
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("menubar-\(style.rawValue)-\(name).png"))
                }
            }
            let r = ImageRenderer(content: HStack(spacing: 12) { PingGlyph(size: 22); PingGlyph(size: 64) }.padding(8).background(Color.white))
            r.scale = 2
            if let cg = r.cgImage { try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("glyph.png")) }
            exit(0)
        }
        if args.contains("--jstest") {
            let login = ScriptEngine.Script(label: "request · post-response", code: """
            const token = res.body?.data?.token;
            if (token) {
              bru.setEnvVar("userToken", token);
            }
            console.log("status", res.status, "token?", !!token);
            test("status is 200", () => expect(res.status).to.equal(200));
            test("has token", () => expect(res.body.data).to.have.property("token").that.is.a("string"));
            test("deliberately failing", () => expect(res("data.user.id")).to.equal(8));
            await Promise.resolve();
            bru.setVar("userId", res("data.user.id"));
            req.setHeader("x-trace", bru.interpolate("{{userToken}}-{{userId}}"));
            """)
            let t0 = Date()
            let out = ScriptEngine.run([login], input: [
                "env": ["host": "https://api"], "envName": "stage", "runtime": [:],
                "req": ["url": "{{host}}/login", "method": "POST", "headers": [:], "body": "{}"],
                "res": ["status": 200, "statusText": "OK", "headers": ["content-type": "application/json"],
                        "body": "{\"data\":{\"token\":\"abc.def\",\"user\":{\"id\":7}}}", "responseTime": 42],
            ], assertions: [["expression": "res.status", "operator": "eq", "value": "200"],
                            ["expression": "res.body.data.user.id", "operator": "gt", "value": "10"]])
            print("ran in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            print("envChanges:", out.state["envChanges"] ?? "-")
            print("runtimeChanges:", out.state["runtimeChanges"] ?? "-")
            print("req headers:", (out.state["req"] as? [String: Any])?["headers"] ?? "-")
            print("logs:", out.state["logs"] ?? "-")
            for t in (out.state["tests"] as? [[String: Any]]) ?? [] { print(" ", (t["passed"] as? Bool) == true ? "✓" : "✗", t["name"] ?? "", t["error"] as? String ?? "") }
            print("errors:", out.errors)
            let loop = ScriptEngine.run([.init(label: "runaway", code: "while (true) {}")], input: [:], timeout: 1)
            print("runaway:", loop.errors.first ?? "-")
            let syntax = ScriptEngine.run([.init(label: "typo", code: "const x = ;")], input: [:])
            print("syntax:", syntax.errors.first?.components(separatedBy: "\n").first ?? "-")
            exit(0)
        }
        if let i = args.firstIndex(of: "--search"), i + 2 < args.count, let c = try? PingCollection(root: URL(fileURLWithPath: args[i + 1])) {
            c.reload()
            let items = QuickSearch.index([c])
            for q in args[(i + 2)...] {
                let t0 = Date()
                let r = QuickSearch.search(q, in: items)
                print("“\(q)”  \(r.count) results in \(Int(Date().timeIntervalSince(t0) * 1000)) ms over \(items.count) requests")
                for x in r.prefix(4) { print("   \(x.item.method.uppercased().padding(toLength: 6, withPad: " ", startingAt: 0)) \(String(x.item.path))\(x.via.map { "   (matched \($0))" } ?? "")") }
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--parse"), i + 2 < args.count {
            let data = (try? Data(contentsOf: URL(fileURLWithPath: args[i + 1]))) ?? Data()
            var r = HTTPResponse(); r.body = data; r.headers = [("Content-Type", args[i + 2])]
            let t0 = Date()
            let doc = ResponseDocument(response: r)
            let ms = Date().timeIntervalSince(t0) * 1000
            print("format=\(doc.format.rawValue) nodes=\(doc.tree?.nodes.count ?? 0) error=\(doc.parseError ?? "-") time=\(Int(ms))ms")
            if let t = doc.tree, t.nodes.count > 3 {
                let last = Int32(t.nodes.count - 1)
                print("last path: \(t.path(of: last))  value: \(t.nodes[Int(last)].value.prefix(40))")
            }
            print(doc.pretty.prefix(220))
            exit(0)
        }
        if let i = args.firstIndex(of: "--dump"), i + 1 < args.count { DumpTool.run(args[i + 1]); exit(0) }
        PingApp.main()
    }
}

/// `Ping --selftest <folder>`: loads a collection, checks every request round-trips, and sends each one.
enum SelfTest {
    static func run(folder: URL) {
        let c: PingCollection
        do { c = try PingCollection(root: folder) } catch { print("load failed:", error.localizedDescription); return }
        let t0 = Date()
        c.reload()
        print(String(format: "scan: %.0f ms", Date().timeIntervalSince(t0) * 1000))
        if CommandLine.arguments.contains("--no-send") { print("requests: \(c.requestCount)"); return }
        c.selectedEnvironmentName = c.environments.first?.name
        print("collection: \(c.name) · \(c.requestCount) requests · env: \(c.selectedEnvironmentName ?? "none")")
        func walk(_ ns: [TreeNode], depth: Int) {
            for n in ns {
                print(String(repeating: "  ", count: depth) + (n.kind == .folder ? "📁 " : "• ") + n.name)
                if let r = n.request {
                    let again = PingRequest(fileURL: r.fileURL, text: r.serialize())
                    if again.serialize() != r.serialize() || r.isDirty { print("    ✗ not stable after round-trip") }
                    send(r, c)
                }
                walk(n.children ?? [], depth: depth + 1)
            }
        }
        walk(c.nodes, depth: 0)
    }

    static func send(_ r: PingRequest, _ c: PingCollection) {
        guard r.isSupported else { return }
        var done = false
        Task { @MainActor in
            let result = await RequestPipeline.run(r, in: c)
            let p = result.request
            let h = (p?.allHTTPHeaderFields ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            print("    → \(p?.httpMethod ?? "-") \(p?.url?.absoluteString ?? "-") → \(result.response.error ?? String(result.response.status))")
            if !h.isEmpty { print("      headers: \(h.joined(separator: ", "))") }
            for l in result.report.logs { print("      console[\(l.phase)]: \(l.text)") }
            for t in result.report.tests { print("      \(t.passed ? "✓" : "✗") \(t.isAssertion ? "assert" : "test  ") \(t.name)\(t.error.map { " — " + $0 } ?? "")") }
            for e in result.report.errors { print("      error: \(e)") }
            for ch in result.report.changed { print("      set \(ch)") }
            done = true
        }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
}

enum DumpTool {
    static func run(_ path: String) {
        let u = URL(fileURLWithPath: path)
        print(PingRequest(fileURL: u, text: (try? String(contentsOf: u, encoding: .utf8)) ?? "").serialize(), terminator: "")
    }
}
