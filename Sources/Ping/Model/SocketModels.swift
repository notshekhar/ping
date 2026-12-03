import Foundation
import Yams

/// A saved message for a WebSocket / UDP request (`messages:` in the file).
struct SocketMessage: Identifiable, Equatable {
    var id = UUID()
    var name = ""
    /// `text`, `json` or `hex` (raw bytes, e.g. `48 65 6c 6c 6f`).
    var type = "json"
    var data = ""
    /// Socket.IO event name (`emit("chat", data)`); ignored for plain WebSockets.
    var event = ""
    var node: Node?

    static func == (a: SocketMessage, b: SocketMessage) -> Bool { a.id == b.id && a.fingerprint == b.fingerprint }
    var fingerprint: [String] { [name, type, data, event] }

    init(name: String = "", type: String = "json", data: String = "", event: String = "", node: Node? = nil) {
        self.name = name; self.type = type; self.data = data; self.event = event; self.node = node
    }

    init(yaml n: Node) {
        self.init(name: n[key: "name"]?.text ?? "", type: n[key: "type"]?.text ?? "text",
                  data: n[key: "data"]?.text ?? n[key: "content"]?.text ?? "", event: n[key: "event"]?.text ?? "", node: n)
    }

    func yaml() -> Node {
        var n = node ?? .map
        n.set("name", name.isEmpty ? nil : .str(name, keeping: n[key: "name"]))
        n.set("type", .str(type, keeping: n[key: "type"]))
        n.set("event", event.isEmpty ? nil : .str(event, keeping: n[key: "event"]))
        if n[key: "content"] != nil { n.set("content", .block(data, keeping: n[key: "content"])) }
        else { n.set("data", .block(data, keeping: n[key: "data"])) }
        return n
    }

    /// The bytes to send, after `{{vars}}` are filled in.
    static func payload(type: String, text: String) -> Data? {
        if type == "hex" {
            let hex = text.filter(\.isHexDigit)
            guard hex.count % 2 == 0 else { return nil }
            var out = Data(capacity: hex.count / 2)
            var i = hex.startIndex
            while i < hex.endIndex {
                let j = hex.index(i, offsetBy: 2)
                guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
                out.append(b); i = j
            }
            return out
        }
        return Data(text.utf8)
    }

    static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined(separator: " ") }
}

/// How a WebSocket / UDP request's mock answers: greetings, reply rules and echo (`mock:` in the file).
struct SocketMock: Equatable {
    var echo = true
    var onConnect: [SocketMessage] = []
    var replies: [SocketReply] = []
    var node: Node?

    static func == (a: SocketMock, b: SocketMock) -> Bool { a.fingerprint == b.fingerprint }
    var fingerprint: [String] {
        [echo ? "1" : "0"] + onConnect.flatMap(\.fingerprint) + replies.flatMap(\.fingerprint)
    }
    var isEmpty: Bool { onConnect.isEmpty && replies.isEmpty }

    init() {}

    init(yaml n: Node?) {
        guard let n else { return }
        node = n
        echo = n[key: "echo"].map(\.isTrue) ?? true
        onConnect = n[key: "onConnect"]?.sequence?.map(SocketMessage.init(yaml:)) ?? []
        replies = n[key: "replies"]?.sequence?.map(SocketReply.init(yaml:)) ?? []
    }

    func yaml() -> Node? {
        var n = node ?? .map
        n.set("echo", echo ? (n[key: "echo"] == nil ? nil : .bool(true)) : .bool(false))
        n.set("onConnect", onConnect.isEmpty ? nil : Node(onConnect.map { $0.yaml() }))
        n.set("replies", replies.isEmpty ? nil : Node(replies.map { $0.yaml() }))
        return n.mapping?.isEmpty == false ? n : nil
    }
}

/// "When a message matches …, reply with …".
struct SocketReply: Identifiable, Equatable {
    var id = UUID()
    /// `text` (contains), `/regex/`, or `json.path=value` (e.g. `type=ping`). Empty matches everything.
    var match = ""
    var reply = SocketMessage()
    var delayMs = 0
    var enabled = true
    var node: Node?

    static func == (a: SocketReply, b: SocketReply) -> Bool { a.id == b.id && a.fingerprint == b.fingerprint }
    var fingerprint: [String] { [match, String(delayMs), enabled ? "1" : "0"] + reply.fingerprint }

    init(match: String = "", reply: SocketMessage = SocketMessage(), delayMs: Int = 0) {
        self.match = match; self.reply = reply; self.delayMs = delayMs
    }

    init(yaml n: Node) {
        node = n
        match = n[key: "when"]?.text ?? ""
        reply = SocketMessage(type: n[key: "type"]?.text ?? "json", data: n[key: "data"]?.text ?? "", event: n[key: "event"]?.text ?? "")
        delayMs = Int(n[key: "delay"]?.text ?? "") ?? 0
        enabled = !(n[key: "disabled"]?.isTrue ?? false)
    }

    func yaml() -> Node {
        var n = node ?? .map
        n.set("when", .str(match, keeping: n[key: "when"]))
        n.set("type", .str(reply.type, keeping: n[key: "type"]))
        n.set("event", reply.event.isEmpty ? nil : .str(reply.event))
        n.set("data", .block(reply.data, keeping: n[key: "data"]))
        n.set("delay", delayMs > 0 ? .int(delayMs) : nil)
        n.set("disabled", enabled ? nil : .bool(true))
        return n
    }

    /// Does an incoming message (text) match this rule?
    func matches(_ text: String) -> Bool {
        let m = match.trimmingCharacters(in: .whitespaces)
        if m.isEmpty || m == "*" { return true }
        if m.count > 2, m.hasPrefix("/"), m.hasSuffix("/") {
            return text.range(of: String(m.dropFirst().dropLast()), options: .regularExpression) != nil
        }
        if let eq = m.firstIndex(of: "="), !m.hasPrefix("{"),
           let json = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) {
            let path = String(m[..<eq]).trimmingCharacters(in: .whitespaces)
            let want = String(m[m.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            return MockTemplate.lookup(path, in: json).map { MockServer.ruleMatches($0, want) } ?? (want == "!")
        }
        return text.localizedCaseInsensitiveContains(m)
    }
}
