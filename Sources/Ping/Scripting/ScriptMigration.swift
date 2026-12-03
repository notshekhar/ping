import Foundation
import Yams

/// Rewrites Bruno-style script code (`bru.*`, `req`, `res`) to Ping's API (`ping.*`, `request`, `response`).
enum ScriptMigration {
    /// Plain renames, applied in order. `(?<![\w$.])` keeps us from touching `xres.` or `a.res.`.
    private static let renames: [(String, String)] = [
        // environment
        (#"(?<![\w$.])bru\.setEnvVar\("#, "ping.env.set("),
        (#"(?<![\w$.])bru\.getEnvVar\("#, "ping.env.get("),
        (#"(?<![\w$.])bru\.hasEnvVar\("#, "ping.env.has("),
        (#"(?<![\w$.])bru\.deleteEnvVar\("#, "ping.env.delete("),
        (#"(?<![\w$.])bru\.getEnvName\(\)"#, "ping.env.name"),
        // runtime variables
        (#"(?<![\w$.])bru\.setVar\("#, "ping.vars.set("),
        (#"(?<![\w$.])bru\.getVar\("#, "ping.vars.get("),
        (#"(?<![\w$.])bru\.hasVar\("#, "ping.vars.has("),
        (#"(?<![\w$.])bru\.deleteVar\("#, "ping.vars.delete("),
        (#"(?<![\w$.])bru\.deleteAllVars\(\)"#, "ping.vars.clear()"),
        (#"(?<![\w$.])bru\.getCollectionVar\("#, "ping.collection.vars.get("),
        (#"(?<![\w$.])bru\.getFolderVar\("#, "ping.folder.vars.get("),
        (#"(?<![\w$.])bru\.getRequestVar\("#, "ping.vars.get("),
        (#"(?<![\w$.])bru\.getProcessEnv\("#, "ping.processEnv("),
        (#"(?<![\w$.])bru\.getCollectionName\(\)"#, "ping.collection.name"),
        (#"(?<![\w$.])bru\.interpolate\("#, "ping.interpolate("),
        (#"(?<![\w$.])bru\.(?:runner\.)?setNextRequest\("#, "ping.next("),
        (#"(?<![\w$.])bru\.runner\.skipRequest\(\)"#, "ping.skip()"),
        (#"(?<![\w$.])bru\.runner\.stopExecution\(\)"#, "ping.stop()"),
        (#"(?<![\w$.])bru\.sleep\("#, "ping.sleep("),
        // response
        (#"(?<![\w$.])res\.getBody\(\)"#, "response.json"),
        (#"(?<![\w$.])res\.body\b"#, "response.json"),
        (#"(?<![\w$.])res\.getStatus\(\)"#, "response.status"),
        (#"(?<![\w$.])res\.status\b"#, "response.status"),
        (#"(?<![\w$.])res\.getStatusText\(\)"#, "response.statusText"),
        (#"(?<![\w$.])res\.statusText\b"#, "response.statusText"),
        (#"(?<![\w$.])res\.getHeader\("#, "response.headers.get("),
        (#"(?<![\w$.])res\.getHeaders\(\)"#, "response.headers.all()"),
        (#"(?<![\w$.])res\.headers\b"#, "response.headers.all()"),
        (#"(?<![\w$.])res\.getResponseTime\(\)"#, "response.time"),
        (#"(?<![\w$.])res\.responseTime\b"#, "response.time"),
        (#"(?<![\w$.])res\.getUrl\(\)"#, "response.url"),
        (#"(?<![\w$.])res\("#, "response("),
        // request (getters)
        (#"(?<![\w$.])req\.getUrl\(\)"#, "request.url"),
        (#"(?<![\w$.])req\.getMethod\(\)"#, "request.method"),
        (#"(?<![\w$.])req\.getName\(\)"#, "request.name"),
        (#"(?<![\w$.])req\.getBody\(\)"#, "request.json"),
        (#"(?<![\w$.])req\.getHeader\("#, "request.headers.get("),
        (#"(?<![\w$.])req\.getHeaders\(\)"#, "request.headers.all()"),
        (#"(?<![\w$.])req\.setHeader\("#, "request.headers.set("),
        (#"(?<![\w$.])req\.deleteHeader\("#, "request.headers.delete("),
    ]

    /// `req.setUrl(x)` → `request.url = x` (balanced parentheses, so nested calls survive).
    private static let setters: [(String, String)] = [
        ("req.setUrl(", "request.url = "), ("req.setMethod(", "request.method = "),
        ("req.setBody(", "request.body = "), ("req.setTimeout(", "request.timeout = "),
    ]

    private static let compiled = renames.map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static func convert(_ code: String) -> String {
        var s = code
        for (re, template) in compiled {
            s = re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length),
                                            withTemplate: NSRegularExpression.escapedTemplate(for: template))
        }
        for (call, assign) in setters { s = rewriteSetter(s, call: call, assign: assign) }
        return s
    }

    private static func rewriteSetter(_ s: String, call: String, assign: String) -> String {
        var out = ""
        var rest = Substring(s)
        while let r = rest.range(of: call) {
            // Skip `xreq.setUrl(` / `a.req.setUrl(`
            if let before = rest[..<r.lowerBound].last, before.isLetter || before.isNumber || before == "_" || before == "$" || before == "." {
                out += rest[..<r.upperBound]; rest = rest[r.upperBound...]; continue
            }
            out += rest[..<r.lowerBound]
            var depth = 1, i = r.upperBound
            var inString: Character?
            while i < rest.endIndex, depth > 0 {
                let c = rest[i]
                if let q = inString { if c == q && rest[rest.index(before: i)] != "\\" { inString = nil } }
                else if c == "\"" || c == "'" || c == "`" { inString = c }
                else if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
                if depth > 0 { i = rest.index(after: i) }
            }
            guard i < rest.endIndex else { out += rest[r.lowerBound...]; return out }
            out += assign + rest[r.upperBound..<i]
            rest = rest[rest.index(after: i)...]
        }
        return out + rest
    }

    /// True if the code still uses Bruno's API.
    static func needsConversion(_ code: String) -> Bool { convert(code) != code }

    struct Report { var filesChanged: [URL] = []; var scriptsChanged = 0; var assertionsChanged = 0 }

    /// Converts every script and assertion in a collection folder. `dryRun` reports without writing.
    static func convertCollection(at root: URL, dryRun: Bool) -> Report {
        var report = Report()
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return report }
        for case let url as URL in e {
            let comps = Set(url.pathComponents)
            if comps.contains("node_modules") || comps.contains(".git") { e.skipDescendants(); continue }
            guard ["yml", "yaml"].contains(url.pathExtension), let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            var doc = YAMLFile.load(text)
            var changed = false
            // request files: runtime.scripts / runtime.assertions; collection & folder files: request.scripts
            for scriptsPath in [["runtime", "scripts"], ["request", "scripts"]] {
                guard let seq = doc.get(path: scriptsPath)?.sequence else { continue }
                var items = Array(seq)
                for i in items.indices {
                    guard let code = items[i][key: "code"]?.text else { continue }
                    let new = convert(code)
                    if new != code {
                        items[i].set("code", .block(new, keeping: items[i][key: "code"]))
                        changed = true; report.scriptsChanged += 1
                    }
                }
                if changed { doc.set(path: scriptsPath, Node(items)) }
            }
            if let seq = doc.get(path: ["runtime", "assertions"])?.sequence {
                var items = Array(seq), any = false
                for i in items.indices {
                    guard let expr = items[i][key: "expression"]?.text else { continue }
                    let new = convert(expr)
                    if new != expr {
                        items[i].set("expression", .str(new, keeping: items[i][key: "expression"]))
                        any = true; report.assertionsChanged += 1
                    }
                }
                if any { doc.set(path: ["runtime", "assertions"], Node(items)); changed = true }
            }
            if changed {
                report.filesChanged.append(url)
                if !dryRun { try? YAMLFile.dump(doc).write(to: url, atomically: true, encoding: .utf8) }
            }
        }
        return report
    }
}
