import Foundation

/// "Copy as …": turns the fully-resolved request (variables, auth, path params, scripts' edits) into code.
enum CodeExport: String, CaseIterable, Identifiable {
    case curl = "cURL"
    case fetch = "JavaScript (fetch)"
    case python = "Python (requests)"
    case httpie = "HTTPie"
    case http = "Raw HTTP"
    case url = "URL"

    var id: String { rawValue }

    func render(_ r: URLRequest) -> String {
        let method = r.httpMethod ?? "GET"
        let url = r.url?.absoluteString ?? ""
        let headers = (r.allHTTPHeaderFields ?? [:]).sorted { $0.key.lowercased() < $1.key.lowercased() }
        let body = r.httpBody.flatMap { String(data: $0, encoding: .utf8) }
        func sq(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        func js(_ s: String) -> String { DataTree.quote(s) }

        switch self {
        case .url:
            return url
        case .curl:
            return HTTPRunner.curl(.init(request: r))
        case .httpie:
            var parts = ["http", method, sq(url)]
            parts += headers.map { sq("\($0.key):\($0.value)") }
            var out = parts.joined(separator: " \\\n  ")
            if let body, !body.isEmpty { out = "printf %s \(sq(body)) | " + out }
            return out
        case .fetch:
            var lines = ["await fetch(\(js(url)), {", "  method: \(js(method)),"]
            if !headers.isEmpty {
                lines.append("  headers: {")
                lines += headers.map { "    \(js($0.key)): \(js($0.value))," }
                lines.append("  },")
            }
            if let body, !body.isEmpty { lines.append("  body: \(js(body)),") }
            lines.append("});")
            return lines.joined(separator: "\n")
        case .python:
            var lines = ["import requests", "", "response = requests.request(", "    \(js(method)),", "    \(js(url)),"]
            if !headers.isEmpty {
                lines.append("    headers={")
                lines += headers.map { "        \(js($0.key)): \(js($0.value))," }
                lines.append("    },")
            }
            if let body, !body.isEmpty { lines.append("    data=\(js(body)),") }
            lines += [")", "print(response.status_code)", "print(response.text)"]
            return lines.joined(separator: "\n")
        case .http:
            let path = r.url.map { u -> String in
                var p = u.path.isEmpty ? "/" : u.path
                if let q = u.query { p += "?" + q }
                return p
            } ?? "/"
            var lines = ["\(method) \(path) HTTP/1.1", "Host: \(r.url?.host ?? "")"]
            lines += headers.map { "\($0.key): \($0.value)" }
            if let body, !body.isEmpty { lines += ["", body] }
            return lines.joined(separator: "\r\n")
        }
    }
}
