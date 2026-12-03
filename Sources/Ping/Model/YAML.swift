import Foundation
import Yams

/// Small helpers for editing a YAML document in place while keeping key order and unknown keys intact.
extension Node {
    static var map: Node { Node([(Node, Node)]()) }

    /// A string scalar that will read back as a string (quotes values like `true`, `42`, `""`; block style for multi-line).
    static func str(_ s: String) -> Node {
        Node(s, .implicit, scalarStyle(for: s))
    }

    /// Like `str`, but keeps the quoting / block style the value already had in the file.
    static func str(_ s: String, keeping old: Node?) -> Node {
        guard let style = old?.scalar?.style else { return .str(s) }
        switch style {
        case .literal, .folded: return Node(s, .implicit, .literal)
        case .singleQuoted where !s.contains("\n"), .doubleQuoted where !s.contains("\n"): return Node(s, .implicit, style)
        case .plain where scalarStyle(for: s) == .any && YAMLEmitter.isPlainSafe(s): return Node(s, .implicit, .plain)
        default: return .str(s)
        }
    }

    /// Bodies, docs and scripts: `|-` block style, like Bruno writes them.
    static func block(_ s: String, keeping old: Node?) -> Node {
        if let st = old?.scalar?.style, st != .literal, st != .folded, !s.contains("\n") { return .str(s, keeping: old) }
        return s.isEmpty ? .str(s) : Node(s, .implicit, .literal)
    }

    static func int(_ i: Int) -> Node { Node(String(i), .implicit, .plain) }
    static func bool(_ b: Bool) -> Node { Node(b ? "true" : "false", .implicit, .plain) }

    private static let nonString = try! NSRegularExpression(
        pattern: #"^(?i:true|false|yes|no|on|off|y|n|null|~|[-+]?(\.inf|\.nan)|0x[0-9a-f]+|0o[0-7]+|[-+]?(\d[\d_]*)?\.?\d*([eE][-+]?\d+)?)$"#)

    static func scalarStyle(for s: String) -> Node.Scalar.Style {
        if s.contains("\n") { return .literal }
        if s.isEmpty || s != s.trimmingCharacters(in: .whitespaces) { return .doubleQuoted }
        let range = NSRange(s.startIndex..., in: s)
        if nonString.firstMatch(in: s, range: range) != nil, s.contains(where: { !$0.isWhitespace }) { return .doubleQuoted }
        return .any
    }

    /// Value of a key in a mapping.
    subscript(key key: String) -> Node? { mapping?[key] }

    /// Scalar text, or `nil` if this isn't a scalar.
    var text: String? { scalar?.string }

    var isTrue: Bool { ["true", "yes", "on"].contains(text?.lowercased() ?? "") }

    /// Set (or remove, with `nil`) a key on a mapping node. Turns a non-mapping into a mapping.
    mutating func set(_ key: String, _ value: Node?) {
        var m = mapping ?? Node.Mapping([])
        m[key] = value
        self = .mapping(m)
    }

    /// Set a nested key, creating intermediate mappings. Removing the last key of a parent removes the parent.
    mutating func set(path: [String], _ value: Node?) {
        guard let first = path.first else { return }
        if path.count == 1 { set(first, value); return }
        var child = self[key: first] ?? .map
        child.set(path: Array(path.dropFirst()), value)
        if let m = child.mapping, m.isEmpty { set(first, nil) } else { set(first, child) }
    }

    func get(path: [String]) -> Node? {
        path.reduce(Optional(self)) { $0?[key: $1] }
    }
}

enum YAMLFile {
    /// Top-level keys that get a blank line before them (matches Bruno's OpenCollection writer).
    private static let blockKeys: Set<String> = [
        "info", "http", "graphql", "grpc", "websocket", "runtime", "settings", "examples", "docs", "items", "request", "variables",
    ]

    static func load(_ text: String) -> Node {
        guard let node = try? Yams.compose(yaml: text), node.mapping != nil else { return .map }
        return node
    }

    /// `like`: the file's previous text. Top-level keys keep whatever blank-line spacing they had there;
    /// new keys get Bruno's style (a blank line before each block).
    static func dump(_ node: Node, like original: String? = nil) -> String {
        guard let m = node.mapping, !m.isEmpty else { return "" }
        let raw = YAMLEmitter.emit(node)
        var spacedBefore: [String: Bool] = [:]
        if let original {
            var prevBlank = false
            for line in original.components(separatedBy: "\n") {
                if !line.hasPrefix(" "), !line.hasPrefix("-"), !line.hasPrefix("#"), let k = line.split(separator: ":", maxSplits: 1).first, !k.isEmpty {
                    spacedBefore[String(k)] = prevBlank
                }
                prevBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
            }
        }
        var out: [String] = []
        for line in raw.components(separatedBy: "\n") {
            if !out.isEmpty, !line.hasPrefix(" "), !line.hasPrefix("-"),
               let key = line.split(separator: ":", maxSplits: 1).first.map(String.init),
               spacedBefore[key] ?? blockKeys.contains(key),
               out.last?.trimmingCharacters(in: .whitespaces).isEmpty == false {
                out.append("")
            }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }
}

/// Block-style YAML writer: 2-space indent, indented lists, and each scalar keeps the style it was read with.
enum YAMLEmitter {
    static func emit(_ node: Node) -> String {
        var lines: [String] = []
        mapping(node.mapping ?? Node.Mapping([]), indent: 0, into: &lines)
        return lines.joined(separator: "\n") + "\n"
    }

    private static func pad(_ n: Int) -> String { String(repeating: " ", count: n) }

    private static func mapping(_ m: Node.Mapping, indent: Int, into lines: inout [String]) {
        for (k, v) in m {
            let key = scalarInline(k.text ?? "", style: k.scalar?.style ?? .any)
            entry(prefix: pad(indent) + key + ":", value: v, indent: indent, into: &lines)
        }
    }

    private static func sequence(_ s: Node.Sequence, indent: Int, into lines: inout [String]) {
        for item in s {
            switch item {
            case .mapping(let m) where !m.isEmpty:
                var sub: [String] = []
                mapping(m, indent: indent + 2, into: &sub)
                sub[0] = pad(indent) + "- " + sub[0].dropFirst(indent + 2)
                lines += sub
            case .sequence(let q) where !q.isEmpty:
                var sub: [String] = []
                sequence(q, indent: indent + 2, into: &sub)
                sub[0] = pad(indent) + "- " + sub[0].dropFirst(indent + 2)
                lines += sub
            default:
                entry(prefix: pad(indent) + "-", value: item, indent: indent, into: &lines)
            }
        }
    }

    /// `prefix` is `key:` or `-`; nested blocks are indented two more spaces than `indent`.
    private static func entry(prefix: String, value v: Node, indent: Int, into lines: inout [String]) {
        switch v {
        case .mapping(let m):
            if m.isEmpty { lines.append(prefix + " {}") } else { lines.append(prefix); mapping(m, indent: indent + 2, into: &lines) }
        case .sequence(let q):
            if q.isEmpty { lines.append(prefix + " []") } else { lines.append(prefix); sequence(q, indent: indent + 2, into: &lines) }
        case .scalar(let sc):
            if sc.style == .literal || sc.style == .folded || (sc.style == .any && sc.string.contains("\n")) {
                lines.append(prefix + " " + blockHeader(sc.string))
                var body = sc.string
                while body.hasSuffix("\n") { body.removeLast() }
                for l in body.components(separatedBy: "\n") { lines.append(l.isEmpty ? "" : pad(indent + 2) + l) }
                let extra = sc.string.reversed().prefix { $0 == "\n" }.count
                if extra > 1 { lines += Array(repeating: "", count: extra - 1) }
            } else {
                lines.append(prefix + " " + scalarInline(sc.string, style: sc.style))
            }
        case .alias:
            lines.append(prefix + " ~")
        }
    }

    private static func blockHeader(_ s: String) -> String {
        let trailing = s.reversed().prefix { $0 == "\n" }.count
        let chomp = trailing == 0 ? "-" : trailing == 1 ? "" : "+"
        let indicator = s.first == " " ? "2" : ""
        return "|" + indicator + chomp
    }

    private static func scalarInline(_ s: String, style: Node.Scalar.Style) -> String {
        switch style {
        case .plain:
            return isPlainSafe(s, allowNonString: true) ? s : single(s)
        case .singleQuoted where !s.contains("\n"):
            return single(s)
        case .doubleQuoted:
            return double(s)
        default:
            if s.contains("\n") { return double(s) }
            if Node.scalarStyle(for: s) == .doubleQuoted { return double(s) }
            return isPlainSafe(s) ? s : single(s)
        }
    }

    private static func single(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }

    private static func double(_ s: String) -> String {
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if ch.value < 0x20 { out += String(format: "\\x%02X", ch.value) } else { out.unicodeScalars.append(ch) }
            }
        }
        return out + "\""
    }

    /// Whether `s` can be written unquoted and still read back as the same text.
    static func isPlainSafe(_ s: String, allowNonString: Bool = false) -> Bool {
        guard let first = s.first, let last = s.last, !first.isWhitespace, !last.isWhitespace else { return false }
        if !allowNonString, Node.scalarStyle(for: s) != .any { return false }
        if "[]{},#&*!|>'\"%@`".contains(first) { return false }
        if "-?:".contains(first), s.count == 1 || s.dropFirst().first == " " { return false }
        if s.contains(": ") || s.contains(" #") || last == ":" || s.contains("\n") || s.contains("\t") { return false }
        return true
    }
}
