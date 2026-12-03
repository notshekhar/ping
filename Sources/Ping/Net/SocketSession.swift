import Foundation
import Network
import Observation

/// A live WebSocket (optionally Socket.IO) or UDP connection, with a timeline of everything sent and received.
@Observable
final class SocketSession {
    enum State: Equatable { case connecting, open, closed, failed(String) }
    enum Direction { case sent, received, system }

    struct Frame: Identifiable {
        let id = UUID()
        let index: Int
        let time: Date
        let offset: TimeInterval
        let direction: Direction
        let text: String
        let binary: Bool
        let size: Int
        /// Socket.IO event name.
        let event: String?
    }

    let kind: String
    let socketIO: Bool
    let target: String
    private(set) var state: State = .connecting
    var frames: [Frame] = []
    let openedAt = Date()
    var sentCount = 0
    var receivedCount = 0
    static let limit = 5000

    @ObservationIgnored private var ws: URLSessionWebSocketTask?
    @ObservationIgnored private var wsSession: URLSession?
    @ObservationIgnored private var udp: NWConnection?
    @ObservationIgnored private var namespace = "/"
    @ObservationIgnored private var pingTimer: Timer?

    var isOpen: Bool { state == .open }
    var isActive: Bool { state == .open || state == .connecting }

    private init(kind: String, socketIO: Bool, target: String) {
        self.kind = kind; self.socketIO = socketIO; self.target = target
    }

    // MARK: Connect

    static func websocket(_ request: URLRequest, protocols: [String] = [], socketIO: Bool) -> SocketSession {
        var r = request
        if socketIO, let u = r.url { r.url = engineIOURL(u) }
        if let u = r.url, var c = URLComponents(url: u, resolvingAgainstBaseURL: false) {
            // http(s) URLs are fine to type; WebSockets need ws(s).
            if c.scheme == "http" { c.scheme = "ws" } else if c.scheme == "https" { c.scheme = "wss" }
            r.url = c.url
        }
        r.httpMethod = "GET"
        r.httpBody = nil
        r.timeoutInterval = 30
        let s = SocketSession(kind: "websocket", socketIO: socketIO, target: r.url?.absoluteString ?? "")
        if socketIO, let u = request.url {
            let path = u.path
            s.namespace = path.isEmpty || path == "/" || path.contains("socket.io") ? "/" : path
        }
        s.system("Connecting to \(s.target)…")
        let delegate = WSDelegate(
            onOpen: { [weak s] proto in DispatchQueue.main.async { s?.didOpen(proto) } },
            onClose: { [weak s] code, reason in DispatchQueue.main.async { s?.didClose(code: code, reason: reason) } },
            onFail: { [weak s] err in DispatchQueue.main.async { s?.fail(err) } })
        let session = URLSession(configuration: HTTPRunner.configuration, delegate: delegate, delegateQueue: nil)
        let task = session.webSocketTask(with: r)
        task.maximumMessageSize = 64 << 20
        s.ws = task
        s.wsSession = session
        task.resume()
        s.receiveWS()
        return s
    }

    static func udp(host: String, port: UInt16) -> SocketSession {
        let s = SocketSession(kind: "udp", socketIO: false, target: "\(host):\(port)")
        s.system("Opening UDP to \(host):\(port)…")
        let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .udp)
        conn.stateUpdateHandler = { [weak s] st in
            DispatchQueue.main.async {
                guard let s else { return }
                switch st {
                case .ready: s.didOpen(nil)
                case .failed(let e): s.fail(e.localizedDescription)
                case .cancelled: if s.state != .closed { s.state = .closed; s.system("Closed") }
                default: break
                }
            }
        }
        s.udp = conn
        conn.start(queue: .global(qos: .userInitiated))
        s.receiveUDP()
        return s
    }

    /// `https://host/ns` → `wss://host/socket.io/?EIO=4&transport=websocket`.
    static func engineIOURL(_ u: URL) -> URL {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
        if !(c.path.contains("socket.io")) { c.path = "/socket.io/" }
        var items = (c.queryItems ?? []).filter { $0.name != "EIO" && $0.name != "transport" }
        items += [URLQueryItem(name: "EIO", value: "4"), URLQueryItem(name: "transport", value: "websocket")]
        c.queryItems = items
        return c.url ?? u
    }

    // MARK: Send

    /// Sends a message. Socket.IO messages are emitted as `event` with JSON (or string) data.
    @discardableResult
    func send(type: String, text: String, event: String = "") -> String? {
        guard isOpen else { return "Not connected" }
        if type == "hex" && SocketMessage.payload(type: "hex", text: text) == nil { return "Not valid hex" }
        if kind == "udp" {
            let data = SocketMessage.payload(type: type, text: text) ?? Data()
            udp?.send(content: data, completion: .contentProcessed { [weak self] err in
                if let err { DispatchQueue.main.async { self?.system("Send failed: \(err.localizedDescription)") } }
            })
            record(.sent, text: type == "hex" ? SocketMessage.hex(data) : text, binary: type == "hex", size: data.count)
            return nil
        }
        if socketIO {
            let name = event.isEmpty ? "message" : event
            let payload: Any = (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) ?? text
            let arr: [Any] = text.isEmpty ? [name] : [name, payload]
            guard let json = try? JSONSerialization.data(withJSONObject: arr, options: [.fragmentsAllowed]) else { return "Couldn't encode" }
            rawSend("42" + nsPrefix + String(decoding: json, as: UTF8.self))
            record(.sent, text: text, size: json.count, event: name)
            return nil
        }
        if type == "hex", let data = SocketMessage.payload(type: "hex", text: text) {
            ws?.send(.data(data)) { [weak self] e in if let e { DispatchQueue.main.async { self?.system("Send failed: \(e.localizedDescription)") } } }
            record(.sent, text: SocketMessage.hex(data), binary: true, size: data.count)
        } else {
            ws?.send(.string(text)) { [weak self] e in if let e { DispatchQueue.main.async { self?.system("Send failed: \(e.localizedDescription)") } } }
            record(.sent, text: text, size: text.utf8.count)
        }
        return nil
    }

    private var nsPrefix: String { namespace == "/" ? "" : namespace + "," }

    private func rawSend(_ s: String) { ws?.send(.string(s)) { _ in } }

    func close() {
        pingTimer?.invalidate()
        if let ws {
            if socketIO { rawSend("41" + nsPrefix) }
            ws.cancel(with: .normalClosure, reason: nil)
            wsSession?.finishTasksAndInvalidate()
        }
        udp?.cancel()
        if state != .closed { state = .closed; system("Disconnected") }
    }

    // MARK: Receive

    private func receiveWS() {
        ws?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let msg):
                DispatchQueue.main.async {
                    switch msg {
                    case .string(let s): self.handleText(s)
                    case .data(let d): self.record(.received, text: SocketMessage.hex(d.prefix(4096)), binary: true, size: d.count)
                    @unknown default: break
                    }
                }
                self.receiveWS()
            case .failure(let e):
                DispatchQueue.main.async { if self.state != .closed { self.fail(e.localizedDescription) } }
            }
        }
    }

    private func receiveUDP() {
        udp?.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                DispatchQueue.main.async {
                    let text = String(data: data, encoding: .utf8)
                    let printable = text.map { !$0.contains { $0.asciiValue.map { $0 < 9 } ?? false } } ?? false
                    self.record(.received, text: printable ? text! : SocketMessage.hex(data), binary: !printable, size: data.count)
                }
            }
            if error == nil { self.receiveUDP() }
        }
    }

    private func handleText(_ s: String) {
        guard socketIO else { record(.received, text: s, size: s.utf8.count); return }
        // Engine.IO / Socket.IO v4 packets.
        guard let type = s.first else { return }
        switch type {
        case "0":
            system("Engine.IO handshake " + String(s.dropFirst()).prefix(120))
            rawSend("40" + nsPrefix)
        case "2": rawSend("3") // ping → pong
        case "4":
            let body = String(s.dropFirst())
            if body.hasPrefix("0") { system("Socket.IO connected " + String(body.dropFirst()).replacingOccurrences(of: nsPrefix, with: "")) }
            else if body.hasPrefix("1") { system("Socket.IO disconnected by server") }
            else if body.hasPrefix("4") { system("Socket.IO error " + String(body.dropFirst())) }
            else if body.hasPrefix("2") || body.hasPrefix("3") {
                var rest = Substring(body.dropFirst())
                if rest.hasPrefix("/"), let comma = rest.firstIndex(of: ",") { rest = rest[rest.index(after: comma)...] }
                while let f = rest.first, f.isNumber { rest = rest.dropFirst() } // ack id
                if let arr = (try? JSONSerialization.jsonObject(with: Data(rest.utf8))) as? [Any] {
                    let event = body.hasPrefix("3") ? "ack" : (arr.first as? String ?? "message")
                    let payload = body.hasPrefix("3") ? arr : Array(arr.dropFirst())
                    let text = payload.count == 1 ? Self.json(payload[0]) : Self.json(payload)
                    record(.received, text: text, size: s.utf8.count, event: event)
                } else {
                    record(.received, text: String(rest), size: s.utf8.count)
                }
            }
        default:
            record(.received, text: s, size: s.utf8.count)
        }
    }

    private static func json(_ v: Any) -> String {
        if let s = v as? String { return s }
        return (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "\(v)"
    }

    // MARK: State

    private func didOpen(_ proto: String?) {
        guard state == .connecting else { return }
        state = .open
        system(kind == "udp" ? "Ready — replies show up here" : "Connected" + (proto.map { " · protocol \($0)" } ?? ""))
    }

    private func didClose(code: Int, reason: String?) {
        guard state != .closed else { return }
        state = .closed
        system("Closed · code \(code)" + (reason.map { " · \($0)" } ?? ""))
    }

    private func fail(_ message: String) {
        guard state != .closed else { return }
        state = .failed(message)
        system("Error: \(message)")
        ws?.cancel(); udp?.cancel()
    }

    func system(_ text: String) { record(.system, text: text, size: 0) }

    private func record(_ d: Direction, text: String, binary: Bool = false, size: Int, event: String? = nil) {
        if d == .sent { sentCount += 1 } else if d == .received { receivedCount += 1 }
        frames.append(Frame(index: frames.count + 1, time: Date(), offset: Date().timeIntervalSince(openedAt), direction: d,
                            text: text, binary: binary, size: size, event: event))
        if frames.count > Self.limit { frames.removeFirst(frames.count - Self.limit) }
    }
}

private final class WSDelegate: NSObject, URLSessionWebSocketDelegate {
    let onOpen: (String?) -> Void
    let onClose: (Int, String?) -> Void
    let onFail: (String) -> Void

    init(onOpen: @escaping (String?) -> Void, onClose: @escaping (Int, String?) -> Void, onFail: @escaping (String) -> Void) {
        self.onOpen = onOpen; self.onClose = onClose; self.onFail = onFail
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol p: String?) { onOpen(p) }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith code: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        onClose(code.rawValue, reason.flatMap { String(data: $0, encoding: .utf8) }.flatMap { $0.isEmpty ? nil : $0 })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if let http = task.response as? HTTPURLResponse, http.statusCode != 101 {
            onFail("Server answered \(http.statusCode) \(HTTPRunner.reason(http.statusCode)) instead of upgrading")
        } else {
            onFail(error.localizedDescription)
        }
    }
}
