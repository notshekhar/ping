import CQuickJS
import Foundation

/// Runs Bruno-style scripts in an isolated QuickJS runtime (fresh per run, memory-capped, time-limited).
enum ScriptEngine {
    struct Script {
        let label: String // e.g. "collection · pre-request"
        let code: String
    }

    struct Output {
        var state: [String: Any] = [:]
        var errors: [String] = []
    }

    private final class Deadline {
        let at: Date
        init(_ seconds: TimeInterval) { at = Date().addingTimeInterval(seconds) }
    }

    /// Runs `scripts` in order (each awaited), then optional `assertions`, against `input` (the JSON state the prelude reads).
    static func run(_ scripts: [Script], input: [String: Any], assertions: [[String: Any]] = [], timeout: TimeInterval = 5) -> Output {
        var out = Output()
        guard let rt = JS_NewRuntime() else { out.errors.append("Couldn't start the JavaScript runtime"); return out }
        defer { JS_FreeRuntime(rt) }
        JS_SetMemoryLimit(rt, 128 * 1024 * 1024)
        JS_SetMaxStackSize(rt, 4 * 1024 * 1024)

        let deadline = Deadline(timeout)
        let opaque = Unmanaged.passRetained(deadline)
        defer { opaque.release() }
        JS_SetInterruptHandler(rt, { _, ptr in
            guard let ptr else { return 0 }
            return Date() > Unmanaged<Deadline>.fromOpaque(ptr).takeUnretainedValue().at ? 1 : 0
        }, opaque.toOpaque())

        guard let ctx = JS_NewContext(rt) else { out.errors.append("Couldn't create a JavaScript context"); return out }
        defer { JS_FreeContext(ctx) }

        func string(_ v: JSValue) -> String {
            guard let c = JS_ToCString(ctx, v) else { return "" }
            defer { JS_FreeCString(ctx, c) }
            return String(cString: c)
        }

        func exception() -> String {
            let e = JS_GetException(ctx)
            defer { JS_FreeValue(ctx, e) }
            var msg = string(e)
            let stack = JS_GetPropertyStr(ctx, e, "stack")
            defer { JS_FreeValue(ctx, stack) }
            if !JS_IsUndefined(stack) {
                let s = string(stack).trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { msg += "\n" + s }
            }
            if msg.contains("interrupted") { msg = "Script timed out after \(Int(timeout))s" }
            return msg
        }

        /// Evaluates code; returns an error message on exception.
        @discardableResult
        func eval(_ code: String, file: String) -> String? {
            let v = code.withCString { JS_Eval(ctx, $0, strlen($0), file, 0 /* JS_EVAL_TYPE_GLOBAL */) }
            defer { JS_FreeValue(ctx, v) }
            return JS_IsException(v) ? exception() : nil
        }

        // Input → global string, parsed by the prelude.
        guard let data = try? JSONSerialization.data(withJSONObject: input),
              let json = String(data: data, encoding: .utf8) else { out.errors.append("Bad script input"); return out }
        let global = JS_GetGlobalObject(ctx)
        json.withCString { JS_SetPropertyStr(ctx, global, "__input", JS_NewString(ctx, $0)) }
        JS_FreeValue(ctx, global)

        if let err = eval(ScriptPrelude.source, file: "prelude.js") { out.errors.append("prelude: " + err); return out }

        // Each script becomes an async function, so `await` works and line numbers stay close (+1).
        var names: [(String, String)] = []
        for (i, s) in scripts.enumerated() where !s.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let fn = "__script\(i)"
            if let err = eval("globalThis.\(fn) = async function () {\n\(s.code)\n};", file: s.label) {
                out.errors.append("\(s.label): \(err)")
            } else {
                names.append((fn, s.label))
            }
        }
        let assertionJSON = (try? JSONSerialization.data(withJSONObject: assertions)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let driver = """
        (async () => {
          const steps = \(String(data: (try? JSONSerialization.data(withJSONObject: names.map { ["fn": $0.0, "label": $0.1] })) ?? Data("[]".utf8), encoding: .utf8) ?? "[]");
          for (const s of steps) {
            try { await globalThis[s.fn](); }
            catch (e) { __state.errors.push(s.label + ": " + (e && e.stack ? String(e) + "\\n" + e.stack : String(e))); }
          }
          globalThis.__runAssertions(\(assertionJSON));
        })().then(() => __finish(), (e) => { __state.errors.push(String(e)); __finish(); });
        """
        if let err = eval(driver, file: "driver.js") { out.errors.append(err) }

        // Drain promise jobs (async scripts / tests).
        while true {
            var jobCtx: OpaquePointer?
            let r = JS_ExecutePendingJob(rt, &jobCtx)
            if r <= 0 {
                if r < 0 { out.errors.append(exception()) }
                break
            }
        }

        let g = JS_GetGlobalObject(ctx)
        let result = JS_GetPropertyStr(ctx, g, "__output")
        if JS_IsString(result),
           let obj = try? JSONSerialization.jsonObject(with: Data(string(result).utf8)) as? [String: Any] {
            out.state = obj
            out.errors += (obj["errors"] as? [String]) ?? []
        } else if out.errors.isEmpty {
            out.errors.append("Script didn't finish (timed out or never resolved)")
        }
        JS_FreeValue(ctx, result)
        JS_FreeValue(ctx, g)
        return out
    }
}

/// What a request's scripts did on the last send.
struct ScriptReport {
    struct Log: Hashable { let phase: String; let level: String; let text: String }
    struct TestResult: Hashable { let name: String; let passed: Bool; let error: String?; let isAssertion: Bool }

    var logs: [Log] = []
    var tests: [TestResult] = []
    var errors: [String] = []
    /// Variables scripts set (`bru.setEnvVar` / `bru.setVar`), for the console.
    var changed: [String] = []
    var duration: TimeInterval = 0

    var passed: Int { tests.filter(\.passed).count }
    var failed: Int { tests.count - passed }
    var isEmpty: Bool { logs.isEmpty && tests.isEmpty && errors.isEmpty && changed.isEmpty }

    mutating func absorb(_ out: ScriptEngine.Output, phase: String) {
        for l in (out.state["logs"] as? [[String: Any]]) ?? [] {
            logs.append(Log(phase: phase, level: l["level"] as? String ?? "log", text: l["text"] as? String ?? ""))
        }
        for t in (out.state["tests"] as? [[String: Any]]) ?? [] {
            tests.append(TestResult(name: t["name"] as? String ?? "", passed: t["passed"] as? Bool ?? false,
                                    error: t["error"] as? String, isAssertion: (t["kind"] as? String) == "assert"))
        }
        errors += out.errors.map { "\(phase): \($0)" }
        for (k, v) in (out.state["envChanges"] as? [String: Any]) ?? [:] { changed.append("env  \(k) = \(Self.short(v))") }
        for (k, v) in (out.state["runtimeChanges"] as? [String: Any]) ?? [:] { changed.append("var  \(k) = \(Self.short(v))") }
    }

    private static func short(_ v: Any) -> String {
        if v is NSNull { return "(deleted)" }
        let s = (v as? String) ?? ((try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? "\(v)")
        return s.count > 60 ? String(s.prefix(57)) + "…" : s
    }
}
