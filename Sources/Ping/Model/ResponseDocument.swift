import Foundation
import Yams

enum BodyFormat: String {
    case json, xml, html, yaml, text, image, binary

    var label: String {
        switch self {
        case .json: "JSON"
        case .xml: "XML"
        case .html: "HTML"
        case .yaml: "YAML"
        case .text: "Text"
        case .image: "Image"
        case .binary: "Binary"
        }
    }

    static func detect(contentType: String, body: Data) -> BodyFormat {
        let ct = contentType.lowercased()
        if ct.hasPrefix("image/") { return .image }
        if ct.contains("json") { return .json }
        if ct.contains("html") { return .html }
        if ct.contains("xml") { return .xml }
        if ct.contains("yaml") || ct.contains("yml") { return .yaml }
        // Sniff the first meaningful byte.
        guard let first = body.prefix(512).first(where: { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09) }) else { return .text }
        if first == UInt8(ascii: "{") || first == UInt8(ascii: "[") { return .json }
        if first == UInt8(ascii: "<") {
            let head = String(decoding: body.prefix(512), as: UTF8.self).lowercased()
            return head.contains("<!doctype html") || head.contains("<html") ? .html : .xml
        }
        if String(data: body.prefix(4096), encoding: .utf8) == nil { return .binary }
        return .text
    }
}

/// One node of a parsed JSON / XML / YAML body, stored flat for speed.
struct DataNode {
    enum Kind: UInt8 { case object, array, string, number, bool, null, element, attribute, text }
    var key: String?
    var kind: Kind
    var value: String
    var parent: Int32
    var depth: UInt16
    var children: [Int32] = []

    var isContainer: Bool { kind == .object || kind == .array || (kind == .element && !children.isEmpty) }
}

final class DataTree {
    var nodes: [DataNode] = []
    let format: BodyFormat
    init(format: BodyFormat) { self.format = format }

    @discardableResult
    func add(_ n: DataNode) -> Int32 {
        nodes.append(n)
        return Int32(nodes.count - 1)
    }

    /// `$.data[0].name` for JSON/YAML, `/root/item[2]/@id` for XML.
    func path(of index: Int32) -> String {
        var parts: [String] = []
        var i = index
        while i >= 0 {
            let n = nodes[Int(i)]
            let p = n.parent
            if p >= 0 {
                let parent = nodes[Int(p)]
                if format == .xml {
                    if n.kind == .attribute { parts.append("@" + (n.key ?? "")) }
                    else if n.kind == .text { parts.append("text()") }
                    else {
                        let same = parent.children.filter { nodes[Int($0)].kind == .element && nodes[Int($0)].key == n.key }
                        let pos = (same.firstIndex(of: i) ?? 0) + 1
                        parts.append((n.key ?? "") + (same.count > 1 ? "[\(pos)]" : ""))
                    }
                } else if parent.kind == .array {
                    parts.append("[\(parent.children.firstIndex(of: i) ?? 0)]")
                } else {
                    let k = n.key ?? ""
                    let simple = k.range(of: #"^[A-Za-z_$][A-Za-z0-9_$]*$"#, options: .regularExpression) != nil
                    parts.append(simple ? "." + k : "[\"" + k.replacingOccurrences(of: "\"", with: "\\\"") + "\"]")
                }
            } else if format == .xml {
                parts.append(n.key ?? "")
            }
            i = p
        }
        let joined = parts.reversed()
        return format == .xml ? "/" + joined.joined(separator: "/") : "$" + joined.joined()
    }

    /// Pretty JSON (or XML) for one subtree, for "Copy Value".
    func text(of index: Int32) -> String {
        var out = ""
        if format == .xml { writeXML(index, indent: 0, into: &out) } else { writeJSON(index, indent: 0, into: &out) }
        return out
    }

    private func writeJSON(_ i: Int32, indent: Int, into out: inout String) {
        let n = nodes[Int(i)]
        let pad = String(repeating: "  ", count: indent + 1), close = String(repeating: "  ", count: indent)
        switch n.kind {
        case .object:
            if n.children.isEmpty { out += "{}"; return }
            out += "{\n"
            for (k, c) in n.children.enumerated() {
                out += pad + Self.quote(nodes[Int(c)].key ?? "") + ": "
                writeJSON(c, indent: indent + 1, into: &out)
                out += k < n.children.count - 1 ? ",\n" : "\n"
            }
            out += close + "}"
        case .array:
            if n.children.isEmpty { out += "[]"; return }
            out += "[\n"
            for (k, c) in n.children.enumerated() {
                out += pad
                writeJSON(c, indent: indent + 1, into: &out)
                out += k < n.children.count - 1 ? ",\n" : "\n"
            }
            out += close + "]"
        case .string: out += Self.quote(n.value)
        default: out += n.value
        }
    }

    private func writeXML(_ i: Int32, indent: Int, into out: inout String) {
        let n = nodes[Int(i)]
        let pad = String(repeating: "  ", count: indent)
        switch n.kind {
        case .element:
            let attrs = n.children.map { nodes[Int($0)] }.filter { $0.kind == .attribute }
                .map { " \($0.key ?? "")=\"\($0.value)\"" }.joined()
            let kids = n.children.filter { nodes[Int($0)].kind != .attribute }
            if kids.isEmpty { out += "\(pad)<\(n.key ?? "")\(attrs)/>\n"; return }
            if kids.count == 1, nodes[Int(kids[0])].kind == .text {
                out += "\(pad)<\(n.key ?? "")\(attrs)>\(nodes[Int(kids[0])].value)</\(n.key ?? "")>\n"; return
            }
            out += "\(pad)<\(n.key ?? "")\(attrs)>\n"
            for c in kids { writeXML(c, indent: indent + 1, into: &out) }
            out += "\(pad)</\(n.key ?? "")>\n"
        default:
            out += pad + n.value + "\n"
        }
    }

    static func quote(_ s: String) -> String {
        var o = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": o += "\\\""
            case "\\": o += "\\\\"
            case "\n": o += "\\n"
            case "\r": o += "\\r"
            case "\t": o += "\\t"
            default: if ch.value < 0x20 { o += String(format: "\\u%04x", ch.value) } else { o.unicodeScalars.append(ch) }
            }
        }
        return o + "\""
    }

    var containerCount: Int { nodes.reduce(0) { $0 + ($1.isContainer ? 1 : 0) } }
}

/// Everything the response pane needs, computed once (off the main thread) per response.
struct ResponseDocument {
    let format: BodyFormat
    /// Formatted text (pretty JSON / XML), or the raw text.
    let pretty: String
    let raw: String
    /// Parsed tree for JSON / XML / YAML bodies (nil if it didn't parse or is too big).
    let tree: DataTree?
    let parseError: String?

    static let treeLimit = 25 * 1024 * 1024

    init(response: HTTPResponse) {
        let format = BodyFormat.detect(contentType: response.contentType, body: response.body)
        self.format = format
        let raw = format == .image || format == .binary ? "" : response.bodyString
        self.raw = raw
        var tree: DataTree?
        var error: String?
        var pretty = raw
        switch format {
        case .json:
            if response.body.count <= Self.treeLimit {
                var p = JSONTreeParser(bytes: [UInt8](response.body))
                if let t = p.parse() { tree = t; pretty = t.text(of: 0) } else { error = p.error }
            }
        case .xml:
            if response.body.count <= Self.treeLimit {
                tree = XMLTreeBuilder.build(response.body)
                if tree == nil { error = "Not well-formed XML" }
                if let doc = try? XMLDocument(data: response.body, options: [.nodePreserveWhitespace]) {
                    pretty = doc.xmlString(options: [.nodePrettyPrint])
                }
            }
        case .yaml:
            if response.body.count <= Self.treeLimit { tree = YAMLTreeBuilder.build(raw) }
        default:
            break
        }
        self.tree = tree
        self.pretty = pretty
        self.parseError = error
    }
}

// MARK: - JSON (order-preserving)

struct JSONTreeParser {
    let b: [UInt8]
    var i = 0
    var error: String?
    private let tree = DataTree(format: .json)

    init(bytes: [UInt8]) { b = bytes }

    mutating func parse() -> DataTree? {
        skip()
        guard i < b.count, value(key: nil, parent: -1, depth: 0) != nil else { error = error ?? "Invalid JSON"; return nil }
        skip()
        if i != b.count { error = "Unexpected data after JSON at byte \(i)"; return nil }
        return tree
    }

    private mutating func skip() {
        while i < b.count, b[i] == 0x20 || b[i] == 0x0A || b[i] == 0x0D || b[i] == 0x09 { i += 1 }
    }

    private mutating func value(key: String?, parent: Int32, depth: UInt16) -> Int32? {
        guard i < b.count, depth < 2000 else { return nil }
        switch b[i] {
        case UInt8(ascii: "{"):
            let me = tree.add(DataNode(key: key, kind: .object, value: "", parent: parent, depth: depth))
            i += 1; skip()
            var kids: [Int32] = []
            if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return me }
            while true {
                skip()
                guard i < b.count, b[i] == UInt8(ascii: "\""), let k = string() else { error = "Expected a key at byte \(i)"; return nil }
                skip()
                guard i < b.count, b[i] == UInt8(ascii: ":") else { error = "Expected ':' at byte \(i)"; return nil }
                i += 1; skip()
                guard let c = value(key: k, parent: me, depth: depth + 1) else { return nil }
                kids.append(c)
                skip()
                guard i < b.count else { return nil }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "}") { i += 1; break }
                error = "Expected ',' or '}' at byte \(i)"; return nil
            }
            tree.nodes[Int(me)].children = kids
            return me
        case UInt8(ascii: "["):
            let me = tree.add(DataNode(key: key, kind: .array, value: "", parent: parent, depth: depth))
            i += 1; skip()
            var kids: [Int32] = []
            if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return me }
            while true {
                skip()
                guard let c = value(key: nil, parent: me, depth: depth + 1) else { return nil }
                kids.append(c)
                skip()
                guard i < b.count else { return nil }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "]") { i += 1; break }
                error = "Expected ',' or ']' at byte \(i)"; return nil
            }
            tree.nodes[Int(me)].children = kids
            return me
        case UInt8(ascii: "\""):
            guard let s = string() else { return nil }
            return tree.add(DataNode(key: key, kind: .string, value: s, parent: parent, depth: depth))
        case UInt8(ascii: "t"), UInt8(ascii: "f"), UInt8(ascii: "n"):
            for (word, kind) in [("true", DataNode.Kind.bool), ("false", .bool), ("null", .null)] {
                let w = Array(word.utf8)
                if i + w.count <= b.count, Array(b[i..<i + w.count]) == w {
                    i += w.count
                    return tree.add(DataNode(key: key, kind: kind, value: word, parent: parent, depth: depth))
                }
            }
            error = "Unexpected token at byte \(i)"; return nil
        default:
            let start = i
            while i < b.count, (b[i] >= 0x30 && b[i] <= 0x39) || b[i] == UInt8(ascii: "-") || b[i] == UInt8(ascii: "+")
                    || b[i] == UInt8(ascii: ".") || b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E") { i += 1 }
            guard i > start else { error = "Unexpected character at byte \(i)"; return nil }
            return tree.add(DataNode(key: key, kind: .number, value: String(decoding: b[start..<i], as: UTF8.self), parent: parent, depth: depth))
        }
    }

    private mutating func string() -> String? {
        i += 1
        let start = i
        var hasEscape = false
        while i < b.count, b[i] != UInt8(ascii: "\"") {
            if b[i] == UInt8(ascii: "\\") { hasEscape = true; i += 1 }
            i += 1
        }
        guard i < b.count else { error = "Unterminated string"; return nil }
        let slice = b[start..<i]
        i += 1
        if !hasEscape { return String(decoding: slice, as: UTF8.self) }
        // Slow path: let Foundation decode escapes for this one string.
        let quoted = [UInt8(ascii: "\"")] + slice + [UInt8(ascii: "\"")]
        return (try? JSONSerialization.jsonObject(with: Data(quoted), options: .fragmentsAllowed)) as? String
            ?? String(decoding: slice, as: UTF8.self)
    }
}

// MARK: - XML

final class XMLTreeBuilder: NSObject, XMLParserDelegate {
    private let tree = DataTree(format: .xml)
    private var stack: [Int32] = []
    private var text = ""
    private var ok = true

    static func build(_ data: Data) -> DataTree? {
        let b = XMLTreeBuilder()
        let p = XMLParser(data: data)
        p.delegate = b
        p.shouldProcessNamespaces = false
        guard p.parse(), b.ok, !b.tree.nodes.isEmpty else { return nil }
        return b.tree
    }

    private func flushText() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        guard !t.isEmpty, let parent = stack.last else { return }
        let id = tree.add(DataNode(key: nil, kind: .text, value: t, parent: parent, depth: UInt16(stack.count)))
        tree.nodes[Int(parent)].children.append(id)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        flushText()
        let parent = stack.last ?? -1
        let me = tree.add(DataNode(key: name, kind: .element, value: "", parent: parent, depth: UInt16(stack.count)))
        if parent >= 0 { tree.nodes[Int(parent)].children.append(me) }
        for (k, v) in attributes.sorted(by: { $0.key < $1.key }) {
            let a = tree.add(DataNode(key: k, kind: .attribute, value: v, parent: me, depth: UInt16(stack.count + 1)))
            tree.nodes[Int(me)].children.append(a)
        }
        stack.append(me)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        flushText()
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }
    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { ok = false }
}

// MARK: - YAML

enum YAMLTreeBuilder {
    static func build(_ text: String) -> DataTree? {
        guard let root = try? Yams.compose(yaml: text) else { return nil }
        let tree = DataTree(format: .yaml)
        func add(_ n: Node, key: String?, parent: Int32, depth: UInt16) -> Int32 {
            switch n {
            case .mapping(let m):
                let me = tree.add(DataNode(key: key, kind: .object, value: "", parent: parent, depth: depth))
                tree.nodes[Int(me)].children = m.map { add($0.value, key: $0.key.string ?? "", parent: me, depth: depth + 1) }
                return me
            case .sequence(let s):
                let me = tree.add(DataNode(key: key, kind: .array, value: "", parent: parent, depth: depth))
                tree.nodes[Int(me)].children = s.map { add($0, key: nil, parent: me, depth: depth + 1) }
                return me
            case .scalar(let sc):
                let kind: DataNode.Kind
                if sc.style != .plain { kind = .string }
                else if ["true", "false", "yes", "no"].contains(sc.string.lowercased()) { kind = .bool }
                else if ["null", "~", ""].contains(sc.string.lowercased()) { kind = .null }
                else if Double(sc.string) != nil { kind = .number }
                else { kind = .string }
                return tree.add(DataNode(key: key, kind: kind, value: sc.string, parent: parent, depth: depth))
            case .alias:
                return tree.add(DataNode(key: key, kind: .null, value: "*alias", parent: parent, depth: depth))
            }
        }
        _ = add(root, key: nil, parent: -1, depth: 0)
        return tree
    }
}
