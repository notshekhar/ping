import Foundation

struct HTTPResponse {
    var status: Int = 0
    var statusText: String = ""
    var headers: [(String, String)] = []
    var body = Data()
    var duration: TimeInterval = 0
    var url: String = ""
    var error: String?

    var contentType: String { headers.first { $0.0.lowercased() == "content-type" }?.1 ?? "" }
    var bodyString: String { String(data: body, encoding: .utf8) ?? String(decoding: body, as: UTF8.self) }
}

/// Resolves `{{var}}` placeholders using Bruno's precedence:
/// request vars → folder vars → environment → collection vars → `process.env` (.env file).
struct VariableResolver {
    /// Highest precedence first, each with a label for the UI ("Request", "Users folder", "Local", …).
    var layers: [(label: String, values: [String: String])]
    var processEnv: [String: String]

    private static let systemEnv = ProcessInfo.processInfo.environment

    init(request: PingRequest, collection: PingCollection) {
        func dict(_ kvs: [KV]) -> [String: String] {
            Dictionary(kvs.filter { $0.enabled && !$0.key.isEmpty }.map { ($0.key, $0.value) }, uniquingKeysWith: { _, b in b })
        }
        var l: [(String, [String: String])] = [("Runtime", collection.runtimeVars), ("Request", dict(request.vars))]
        l += collection.folderScopes(for: request).map { ("Folder", dict($0.vars)) }
        if let env = collection.selectedEnvironment { l.append((env.name, dict(env.vars))) }
        l.append(("Collection", dict(collection.settings.vars)))
        layers = l
        processEnv = collection.dotenv.merging(Self.systemEnv) { a, _ in a }
    }

    /// Value and where it came from, or nil if nothing defines it.
    func resolve(_ name: String) -> (value: String, source: String)? {
        if name.hasPrefix("process.env.") {
            return processEnv[String(name.dropFirst(12))].map { ($0, ".env") }
        }
        for layer in layers { if let v = layer.values[name] { return (v, layer.label) } }
        return nil
    }

    func lookup(_ name: String) -> String? { resolve(name)?.value }

    private static let regex = try! NSRegularExpression(pattern: #"\{\{\s*([^{}]+?)\s*\}\}"#)

    func interpolate(_ s: String) -> String {
        var out = s
        for _ in 0..<5 { // nested vars like {{a}} -> "{{b}}"
            let ns = out as NSString
            let matches = Self.regex.matches(in: out, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty { break }
            var changed = false
            let result = NSMutableString(string: out)
            for m in matches.reversed() {
                let name = ns.substring(with: m.range(at: 1))
                if let v = lookup(name) {
                    result.replaceCharacters(in: m.range, with: v)
                    changed = true
                }
            }
            out = result as String
            if !changed { break }
        }
        return out
    }

    /// Names in `s` that don't resolve — shown as warnings in the UI.
    func unresolved(in s: String) -> [String] {
        let ns = s as NSString
        return Self.regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
            .filter { lookup($0) == nil }
    }
}

enum HTTPRunner {
    struct Prepared {
        var request: URLRequest
        var bodyDescription: String? = nil
    }

    static func prepare(_ req: PingRequest, in collection: PingCollection) throws -> Prepared {
        let vars = VariableResolver(request: req, collection: collection)
        let i = vars.interpolate

        // Fill `:name` path segments first (values may themselves contain {{vars}}).
        var rawURL = req.url
        for p in req.pathParams where !p.key.isEmpty && !p.value.isEmpty {
            let value = i(p.value).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? p.value
            rawURL = rawURL.replacingOccurrences(of: #"(?<=/):\#(NSRegularExpression.escapedPattern(for: p.key))(?=/|\?|#|$)"#,
                                                 with: NSRegularExpression.escapedTemplate(for: value), options: .regularExpression)
        }
        var urlString = i(rawURL).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlString.isEmpty else { throw PingError.message("Enter a URL first.") }
        if !urlString.contains("://") { urlString = "http://" + urlString }
        guard let url = URL(string: urlString)
            ?? urlString.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
        else { throw PingError.message("Invalid URL: \(urlString)") }

        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 60)
        r.httpMethod = req.method.uppercased()

        // Headers: collection → folders (outer → inner) → request; later wins.
        let scopes = collection.folderScopes(for: req)
        var headers: [(String, String)] = []
        func merge(_ kvs: [KV]) {
            for h in kvs where h.enabled && !h.key.isEmpty {
                let k = i(h.key)
                headers.removeAll { $0.0.lowercased() == k.lowercased() }
                headers.append((k, i(h.value)))
            }
        }
        merge(collection.settings.headers)
        for s in scopes.reversed() { merge(s.headers) }
        merge(req.headers)
        func hasHeader(_ name: String) -> Bool { headers.contains { $0.0.lowercased() == name.lowercased() } }

        // Auth — walk up the inherit chain.
        var mode = req.authModeRaw, token = req.bearerToken, user = req.basicUser, pass = req.basicPass
        for s in scopes + [collection.settings] where mode == "inherit" {
            mode = s.auth.mode; token = s.auth.bearerToken; user = s.auth.basicUser; pass = s.auth.basicPass
        }
        if !hasHeader("Authorization") {
            switch mode {
            case "bearer" where !i(token).isEmpty: headers.append(("Authorization", "Bearer " + i(token)))
            case "basic":
                let cred = Data("\(i(user)):\(i(pass))".utf8).base64EncodedString()
                headers.append(("Authorization", "Basic " + cred))
            default: break
            }
        }

        // Body
        var bodyDescription: String? = nil
        func setBody(_ s: String, _ contentType: String) {
            r.httpBody = Data(s.utf8)
            bodyDescription = s
            if !hasHeader("Content-Type") { headers.append(("Content-Type", contentType)) }
        }
        switch req.bodyMode {
        case .none: break
        case .json: setBody(i(req.bodyJSON), "application/json")
        case .text: setBody(i(req.bodyText), "text/plain")
        case .xml: setBody(i(req.bodyXML), "application/xml")
        case .graphql:
            var payload: [String: Any] = ["query": i(req.bodyGraphQL)]
            let v = i(req.bodyGraphQLVars).trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(v.utf8)) else {
                    throw PingError.message("GraphQL variables are not valid JSON.")
                }
                payload["variables"] = obj
            }
            let data = try JSONSerialization.data(withJSONObject: payload)
            setBody(String(decoding: data, as: UTF8.self), "application/json")
        case .formUrlEncoded:
            var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
            let s = req.formFields.filter { $0.enabled && !$0.key.isEmpty }.map {
                (i($0.key).addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "=" +
                (i($0.value).addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
            }.joined(separator: "&")
            setBody(s, "application/x-www-form-urlencoded")
        case .file:
            guard !req.bodyFilePath.isEmpty else { break }
            let url = FileBody.resolve(req.bodyFilePath, root: collection.root)
            guard let data = try? Data(contentsOf: url) else { throw PingError.message("Can't read file \(url.path)") }
            r.httpBody = data
            bodyDescription = "<file \(url.lastPathComponent), \(data.count) bytes>"
            if !hasHeader("Content-Type") {
                headers.append(("Content-Type", req.bodyFileContentType.isEmpty ? FileBody.mimeType(for: url) : i(req.bodyFileContentType)))
            }
        case .multipartForm:
            let boundary = "----PingBoundary" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            var data = Data()
            var desc: [String] = []
            for f in req.multipart where f.enabled && !f.key.isEmpty {
                let partType: String? = f.contentType.isEmpty ? nil : f.contentType
                let raw = f.value
                let key = i(f.key), value = i(raw)
                if value.hasPrefix("@file("), value.hasSuffix(")") {
                    let paths = String(value.dropFirst(6).dropLast()).split(separator: "|").map(String.init)
                    for p in paths {
                        let fileURL = FileBody.resolve(p, root: collection.root)
                        guard let fileData = try? Data(contentsOf: fileURL) else { throw PingError.message("Can't read file \(fileURL.path)") }
                        data.append(Data("--\(boundary)\r\n".utf8))
                        data.append(Data("Content-Disposition: form-data; name=\"\(key)\"; filename=\"\(fileURL.lastPathComponent)\"\r\nContent-Type: \(partType ?? FileBody.mimeType(for: fileURL))\r\n\r\n".utf8))
                        data.append(fileData)
                        data.append(Data("\r\n".utf8))
                        desc.append("\(key): <file \(fileURL.lastPathComponent), \(fileData.count) bytes>")
                    }
                } else {
                    let typeLine = partType.map { "Content-Type: \($0)\r\n" } ?? ""
                    data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\(typeLine)\r\n\(value)\r\n".utf8))
                    desc.append("\(key): \(value)")
                }
            }
            data.append(Data("--\(boundary)--\r\n".utf8))
            r.httpBody = data
            bodyDescription = desc.joined(separator: "\n")
            if !hasHeader("Content-Type") { headers.append(("Content-Type", "multipart/form-data; boundary=\(boundary)")) }
        }

        for (k, v) in headers { r.addValue(v, forHTTPHeaderField: k) }
        return Prepared(request: r, bodyDescription: bodyDescription)
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = HTTPCookieStorage.shared
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.httpAdditionalHeaders = ["User-Agent": "Ping/1.0"]
        return URLSession(configuration: c)
    }()

    static func send(_ prepared: Prepared) async -> HTTPResponse {
        let start = Date()
        do {
            let (data, resp) = try await session.data(for: prepared.request)
            let http = resp as? HTTPURLResponse
            var out = HTTPResponse()
            out.duration = Date().timeIntervalSince(start)
            out.status = http?.statusCode ?? 0
            out.statusText = HTTPRunner.reason(out.status)
            out.headers = (http?.allHeaderFields ?? [:]).map { ("\($0.key)", "\($0.value)") }.sorted { $0.0.lowercased() < $1.0.lowercased() }
            out.body = data
            out.url = resp.url?.absoluteString ?? ""
            return out
        } catch {
            var out = HTTPResponse()
            out.duration = Date().timeIntervalSince(start)
            out.error = (error as NSError).code == NSURLErrorCancelled ? "Request cancelled" : error.localizedDescription
            return out
        }
    }

    /// Standard reason phrases (Foundation's localized strings say "no error" for 200).
    static func reason(_ code: Int) -> String {
        let phrases: [Int: String] = [
            100: "Continue", 101: "Switching Protocols", 200: "OK", 201: "Created", 202: "Accepted", 204: "No Content",
            206: "Partial Content", 301: "Moved Permanently", 302: "Found", 303: "See Other", 304: "Not Modified",
            307: "Temporary Redirect", 308: "Permanent Redirect", 400: "Bad Request", 401: "Unauthorized",
            402: "Payment Required", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 406: "Not Acceptable",
            408: "Request Timeout", 409: "Conflict", 410: "Gone", 411: "Length Required", 412: "Precondition Failed",
            413: "Payload Too Large", 415: "Unsupported Media Type", 422: "Unprocessable Entity", 423: "Locked",
            425: "Too Early", 428: "Precondition Required", 429: "Too Many Requests", 431: "Headers Too Large",
            451: "Unavailable For Legal Reasons", 500: "Internal Server Error", 501: "Not Implemented", 502: "Bad Gateway",
            503: "Service Unavailable", 504: "Gateway Timeout", 505: "HTTP Version Not Supported",
        ]
        return phrases[code] ?? HTTPURLResponse.localizedString(forStatusCode: code).capitalized
    }

    static func curl(_ p: Prepared) -> String {
        let r = p.request
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let method = r.httpMethod ?? "GET"
        var lines = ["curl " + (method == "GET" ? "" : "-X \(method) ") + q(r.url?.absoluteString ?? "")]
        for (k, v) in (r.allHTTPHeaderFields ?? [:]).sorted(by: { $0.key.lowercased() < $1.key.lowercased() }) {
            lines.append("-H " + q("\(k): \(v)"))
        }
        if let body = r.httpBody, !body.isEmpty {
            if let s = String(data: body, encoding: .utf8) { lines.append("--data-raw " + q(s)) }
            else { lines.append("--data-binary @-  # \(body.count) bytes of binary data") }
        }
        return lines.joined(separator: " \\\n  ")
    }
}

enum JSONFormatter {
    private static let varPattern = try! NSRegularExpression(pattern: #"\{\{[^{}]*\}\}"#)

    /// `{{vars}}` are replaced with `0` so a body like `{"id": {{id}}}` still validates.
    static func masked(_ s: String) -> String {
        varPattern.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "0")
    }

    /// nil when valid; otherwise a short message like "Line 3, column 8: Badly formed object".
    static func validationError(_ s: String) -> String? {
        let t = masked(s).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        do {
            _ = try JSONSerialization.jsonObject(with: Data(t.utf8), options: [.fragmentsAllowed])
            return nil
        } catch {
            let desc = ((error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String) ?? error.localizedDescription
            if let r = desc.range(of: #"line (\d+), column (\d+)"#, options: .regularExpression) {
                let nums = desc[r].components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
                let head = desc.components(separatedBy: " around").first ?? desc
                return "Line \(nums.first ?? "?"), column \(nums.last ?? "?"): \(head.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))"
            }
            return desc
        }
    }

    /// Re-indents JSON text without reparsing, so key order and number formatting are preserved. `{{vars}}` are kept as-is.
    static func pretty(_ s: String, indent: String = "  ") -> String? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first == "{" || first == "[", validationError(trimmed) == nil else { return nil }
        return reflow(trimmed, indent: indent)
    }

    /// One line, no insignificant whitespace.
    static func minify(_ s: String) -> String? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validationError(trimmed) == nil else { return nil }
        return reflow(trimmed, indent: nil)
    }

    private static func reflow(_ text: String, indent: String?) -> String {
        var out = "", level = 0, inString = false, escaped = false
        let chars = Array(text)
        var idx = 0
        func newline() { if let indent { out += "\n" + String(repeating: indent, count: level) } }
        while idx < chars.count {
            let c = chars[idx]
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "{", idx + 1 < chars.count, chars[idx + 1] == "{" {
                // {{var}} outside a string: copy verbatim
                var j = idx
                while j + 1 < chars.count, !(chars[j] == "}" && chars[j + 1] == "}") { j += 1 }
                out += String(chars[idx...min(j + 1, chars.count - 1)])
                idx = j + 1
            } else {
                switch c {
                case "\"": inString = true; out.append(c)
                case "{", "[":
                    var j = idx + 1
                    while j < chars.count, chars[j].isWhitespace { j += 1 }
                    if j < chars.count, chars[j] == (c == "{" ? "}" : "]") { out += String(c) + String(chars[j]); idx = j }
                    else { out.append(c); level += 1; newline() }
                case "}", "]": level -= 1; newline(); out.append(c)
                case ",": out.append(c); newline()
                case ":": out += indent == nil ? ":" : ": "
                case _ where c.isWhitespace: break
                default: out.append(c)
                }
            }
            idx += 1
        }
        return out
    }
}

import UniformTypeIdentifiers

/// Helpers for file bodies / multipart file parts.
enum FileBody {
    /// Paths are stored relative to the collection when the file lives inside it (portable across clones).
    static func resolve(_ path: String, root: URL) -> URL {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        if path.hasPrefix("~") { return URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
        return root.appendingPathComponent(path)
    }

    static func storedPath(for url: URL, root: URL) -> String {
        let p = url.standardizedFileURL.path, r = root.standardizedFileURL.path + "/"
        if p.hasPrefix(r) { return String(p.dropFirst(r.count)) }
        let home = NSHomeDirectory() + "/"
        return p.hasPrefix(home) ? "~/" + p.dropFirst(home.count) : p
    }

    static func mimeType(for url: URL) -> String {
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    static func size(_ url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }
}
