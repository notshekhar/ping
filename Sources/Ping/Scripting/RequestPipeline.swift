import Foundation

/// Send a request with its scripts: pre-request → interpolate & send → post-response, tests and assertions.
@MainActor
enum RequestPipeline {
    struct Result {
        var response: HTTPResponse
        var request: URLRequest?
        var report: ScriptReport
        /// A script called `ping.stop()` — the runner stops after this request.
        var stop = false
    }

    static func run(_ r: PingRequest, in c: PingCollection) async -> Result {
        var report = ScriptReport()
        let started = Date()
        // Folders come back innermost-first.
        let folders = c.folderScopes(for: r)

        // 1. Pre-request: collection → folders (outer → inner) → request.
        let pre = scripts(c, folders.reversed(), r, \.pre, label: "pre-request")
        var reqState: [String: Any]?
        var stop = false
        if !pre.isEmpty {
            let input = baseInput(r, c, folders: folders)
            let out = await background { ScriptEngine.run(pre, input: input) }
            apply(out, to: c, report: &report, phase: "pre-request")
            reqState = out.state["req"] as? [String: Any]
            stop = out.state["stop"] as? Bool ?? false
            if out.state["skip"] as? Bool == true {
                report.duration = Date().timeIntervalSince(started)
                return Result(response: HTTPResponse(error: "Skipped by bru.runner.skipRequest()"), request: nil, report: report)
            }
            if !out.errors.isEmpty {
                report.duration = Date().timeIntervalSince(started)
                return Result(response: HTTPResponse(error: "Pre-request script failed — see the Console tab"), request: nil, report: report)
            }
        }

        // 2. Build (variables now include anything the scripts set) + apply script edits to req.
        var prepared: HTTPRunner.Prepared
        do { prepared = try HTTPRunner.prepare(r, in: c) } catch {
            return Result(response: HTTPResponse(error: error.localizedDescription), request: nil, report: report)
        }
        if let s = reqState, let changed = s["changed"] as? [String: Any], !changed.isEmpty {
            applyRequestEdits(s, changed: changed, to: &prepared.request, r: r, c: c)
        }

        // Mock server set to catch Ping's own requests: same path and query, local host.
        if let m = AppState.shared.runningMock(for: c), m.routeApp, let u = prepared.request.url, let mocked = m.rewrite(u) {
            prepared.request.url = mocked
        }

        // 3. Send.
        let response = await HTTPRunner.send(prepared, onStream: { r.stream = $0 })

        // 4. Post-response + tests (request → folders inner → outer → collection) + assertions.
        let post = scripts(c, folders, r, \.post, label: "post-response", reversed: true)
        let tests = scripts(c, folders, r, \.tests, label: "tests", reversed: true)
        let assertions = r.assertions.filter { $0.enabled && !$0.expression.isEmpty }.map(\.json)
        if response.error == nil, !(post.isEmpty && tests.isEmpty && assertions.isEmpty) {
            var input = baseInput(r, c, folders: folders)
            input["res"] = [
                "status": response.status, "statusText": response.statusText,
                "headers": Dictionary(response.headers.map { ($0.0.lowercased(), $0.1) }, uniquingKeysWith: { a, _ in a }),
                "body": response.bodyString, "responseTime": Int(response.duration * 1000),
                "url": response.url, "size": response.body.count,
            ]
            let out = await background { ScriptEngine.run(post + tests, input: input, assertions: assertions) }
            apply(out, to: c, report: &report, phase: "post-response")
            stop = stop || (out.state["stop"] as? Bool ?? false)
        }
        report.duration = Date().timeIntervalSince(started)
        return Result(response: response, request: prepared.request, report: report, stop: stop)
    }

    // MARK: Pieces

    private static func scripts(_ c: PingCollection, _ folders: [ScopeSettings], _ r: PingRequest,
                                _ kp: KeyPath<Scripts, String>, label: String, reversed: Bool = false) -> [ScriptEngine.Script] {
        var list: [ScriptEngine.Script] = [.init(label: "collection · \(label)", code: c.settings.scripts[keyPath: kp])]
        list += folders.map { .init(label: "folder \($0.name) · \(label)", code: $0.scripts[keyPath: kp]) }
        list.append(.init(label: "request · \(label)", code: r.scripts[keyPath: kp]))
        if reversed { list.reverse() }
        return list.filter { !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func dict(_ kvs: [KV]) -> [String: String] {
        Dictionary(kvs.filter { $0.enabled && !$0.key.isEmpty }.map { ($0.key, $0.value) }, uniquingKeysWith: { _, b in b })
    }

    private static func baseInput(_ r: PingRequest, _ c: PingCollection, folders: [ScopeSettings]) -> [String: Any] {
        var folderVars: [String: String] = [:]
        for f in folders.reversed() { folderVars.merge(dict(f.vars)) { _, b in b } }
        // Effective headers before auth: collection → folders → request.
        var headers: [String: String] = [:]
        for h in c.settings.headers + folders.reversed().flatMap(\.headers) + r.headers where h.enabled && !h.key.isEmpty {
            if let k = headers.keys.first(where: { $0.lowercased() == h.key.lowercased() }) { headers[k] = nil }
            headers[h.key] = h.value
        }
        let body: String
        switch r.bodyMode {
        case .json: body = r.bodyJSON
        case .text: body = r.bodyText
        case .xml: body = r.bodyXML
        case .graphql: body = r.bodyGraphQL
        default: body = ""
        }
        return [
            "env": dict(c.selectedEnvironment?.vars ?? []),
            "envName": c.selectedEnvironmentName ?? NSNull(),
            "runtime": c.runtimeVars,
            "collectionVars": dict(c.settings.vars),
            "folderVars": folderVars,
            "requestVars": dict(r.vars),
            "processEnv": c.dotenv,
            "collectionName": c.name,
            "cwd": c.root.path,
            "req": ["url": r.url, "method": r.method.uppercased(), "headers": headers, "body": body,
                    "name": r.name, "authMode": r.authModeRaw],
        ]
    }

    /// Env / runtime variable changes from a script run go back into the collection.
    private static func apply(_ out: ScriptEngine.Output, to c: PingCollection, report: inout ScriptReport, phase: String) {
        report.absorb(out, phase: phase)
        func text(_ v: Any) -> String? {
            if v is NSNull { return nil }
            if let s = v as? String { return s }
            return (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) }
        }
        let persist = (out.state["persist"] as? [String: Any]) ?? [:]
        if let changes = out.state["envChanges"] as? [String: Any], !changes.isEmpty {
            if let env = c.selectedEnvironment {
                for (k, v) in changes {
                    if let value = text(v) {
                        if let i = env.vars.firstIndex(where: { $0.key == k }) { env.vars[i].value = value; env.vars[i].enabled = true }
                        else { env.vars.append(KV(key: k, value: value)) }
                    } else {
                        env.vars.removeAll { $0.key == k }
                    }
                }
                if !persist.isEmpty { try? env.save() }
            } else {
                // No environment selected: keep the values usable for this session.
                for (k, v) in changes { c.runtimeVars[k] = text(v) }
                report.logs.append(.init(phase: phase, level: "warn",
                                         text: "No environment selected — bru.setEnvVar values were kept as runtime variables"))
            }
        }
        for (k, v) in (out.state["runtimeChanges"] as? [String: Any]) ?? [:] { c.runtimeVars[k] = text(v) }
    }

    /// `req.setUrl / setMethod / setHeader / setBody` from pre-request scripts.
    private static func applyRequestEdits(_ s: [String: Any], changed: [String: Any], to req: inout URLRequest, r: PingRequest, c: PingCollection) {
        let i = VariableResolver(request: r, collection: c).interpolate
        if changed["url"] != nil, let u = s["url"] as? String {
            var str = i(u)
            if !str.contains("://") { str = "http://" + str }
            if let url = URL(string: str) ?? str.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:)) {
                req.url = url
            }
        }
        if changed["method"] != nil, let m = s["method"] as? String { req.httpMethod = m }
        if changed["headers"] != nil, let h = s["headers"] as? [String: Any] {
            // Drop headers the script removed, keep auth/content-type that Ping adds itself.
            let keep: Set<String> = ["authorization", "content-type"]
            for k in (req.allHTTPHeaderFields ?? [:]).keys where !keep.contains(k.lowercased()) && h[k] == nil {
                req.setValue(nil, forHTTPHeaderField: k)
            }
            for (k, v) in h { req.setValue(i("\(v)"), forHTTPHeaderField: k) }
        }
        if changed["body"] != nil { req.httpBody = (s["body"] as? String).map { Data(i($0).utf8) } }
        if changed["timeout"] != nil, let t = s["timeout"] as? Double, t > 0 { req.timeoutInterval = t / 1000 }
    }

    private static func background<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async { cont.resume(returning: work()) }
        }
    }
}
