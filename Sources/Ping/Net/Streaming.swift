import Foundation
import Observation

/// One Server-Sent Event.
struct SSEEvent: Identifiable {
    let id = UUID()
    let index: Int
    let time: Date
    /// Seconds since the stream opened.
    let offset: TimeInterval
    let event: String
    let data: String
    let lastEventID: String?
    let retry: Int?
}

/// A live `text/event-stream` response. The UI watches this while the request is still in flight.
@Observable
final class EventStream {
    var events: [SSEEvent] = []
    var isOpen = true
    var comments = 0
    var bytes = 0
    let openedAt = Date()
    var closedAt: Date?
    static let limit = 5000

    func append(_ parsed: [SSEParser.Parsed]) {
        for p in parsed {
            events.append(SSEEvent(index: events.count + 1, time: Date(), offset: Date().timeIntervalSince(openedAt),
                                   event: p.event, data: p.data, lastEventID: p.id, retry: p.retry))
        }
        if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
    }
}

/// Incremental SSE parser (WHATWG rules: `field: value` lines, blank line dispatches).
struct SSEParser {
    struct Parsed { var event: String; var data: String; var id: String?; var retry: Int? }

    private var buffer = Data()
    private var event = ""
    private var data: [String] = []
    private var id: String?
    private var retry: Int?
    private(set) var comments = 0

    mutating func feed(_ chunk: Data) -> [Parsed] {
        buffer.append(chunk)
        var out: [Parsed] = []
        while let nl = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            var line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
            var next = buffer.index(after: nl)
            // \r\n counts as one line ending.
            if buffer[nl] == 0x0D {
                if next == buffer.endIndex { break } // wait: might be followed by \n
                if buffer[next] == 0x0A { next = buffer.index(after: next) }
            }
            buffer = Data(buffer[next...])
            if line.hasSuffix("\r") { line.removeLast() }
            if let p = handle(line) { out.append(p) }
        }
        return out
    }

    /// Flushes a final event that wasn't followed by a blank line.
    mutating func finish() -> [Parsed] {
        var out: [Parsed] = []
        if !buffer.isEmpty, let p = handle(String(decoding: buffer, as: UTF8.self)) { out.append(p) }
        buffer = Data()
        if let p = handle("") { out.append(p) }
        return out
    }

    private mutating func handle(_ line: String) -> Parsed? {
        if line.isEmpty {
            defer { event = ""; data = []; retry = nil }
            guard !data.isEmpty || !event.isEmpty else { return nil }
            return Parsed(event: event.isEmpty ? "message" : event, data: data.joined(separator: "\n"), id: id, retry: retry)
        }
        if line.hasPrefix(":") { comments += 1; return nil }
        let field: String
        var value: String
        if let c = line.firstIndex(of: ":") {
            field = String(line[..<c])
            value = String(line[line.index(after: c)...])
            if value.hasPrefix(" ") { value.removeFirst() }
        } else {
            field = line; value = ""
        }
        switch field {
        case "event": event = value
        case "data": data.append(value)
        case "id": id = value
        case "retry": retry = Int(value)
        default: break
        }
        return nil
    }
}

/// Runs one HTTP request with a delegate so `text/event-stream` responses can be shown as they arrive.
final class StreamingFetch: NSObject, URLSessionDataDelegate {
    private var continuation: CheckedContinuation<HTTPResponse, Never>?
    private var out = HTTPResponse()
    private let started = Date()
    private var parser = SSEParser()
    private var stream: EventStream?
    private let onStream: @MainActor (EventStream) -> Void
    private var task: URLSessionDataTask?
    private var cancelled = false
    private let lock = NSLock()
    /// Streams can run forever; keep only this much of the raw text.
    private static let streamBodyLimit = 4 << 20

    init(onStream: @escaping @MainActor (EventStream) -> Void) { self.onStream = onStream }

    func run(_ request: URLRequest, configuration: URLSessionConfiguration) async -> HTTPResponse {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<HTTPResponse, Never>) in
                lock.withLock { continuation = c }
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                let t = session.dataTask(with: request)
                let already = lock.withLock { () -> Bool in task = t; return cancelled }
                t.resume()
                if already { t.cancel() }
                session.finishTasksAndInvalidate()
            }
        } onCancel: {
            let t = lock.withLock { () -> URLSessionDataTask? in cancelled = true; return task }
            t?.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        out.status = http?.statusCode ?? 0
        out.statusText = HTTPRunner.reason(out.status)
        out.headers = (http?.allHeaderFields ?? [:]).map { ("\($0.key)", "\($0.value)") }.sorted { $0.0.lowercased() < $1.0.lowercased() }
        out.url = response.url?.absoluteString ?? ""
        if out.contentType.lowercased().contains("text/event-stream") {
            let s = EventStream()
            stream = s
            let cb = onStream
            DispatchQueue.main.async { cb(s) }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let stream else { out.body.append(data); return }
        if out.body.count < Self.streamBodyLimit { out.body.append(data) }
        let parsed = parser.feed(data)
        let comments = parser.comments
        DispatchQueue.main.async {
            stream.bytes += data.count
            stream.comments = comments
            if !parsed.isEmpty { stream.append(parsed) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        out.duration = Date().timeIntervalSince(started)
        let wasCancelled = lock.withLock { cancelled }
        if let error {
            let code = (error as NSError).code
            // Stopping a stream is the normal way to end it — keep what arrived.
            if !(stream != nil && code == NSURLErrorCancelled) {
                out.error = code == NSURLErrorCancelled || wasCancelled ? "Request cancelled" : error.localizedDescription
            }
        }
        if let stream {
            let rest = parser.finish()
            DispatchQueue.main.async {
                if !rest.isEmpty { stream.append(rest) }
                stream.isOpen = false
                stream.closedAt = Date()
            }
        }
        let c = lock.withLock { () -> CheckedContinuation<HTTPResponse, Never>? in defer { continuation = nil }; return continuation }
        c?.resume(returning: out)
    }
}
