import Foundation
import Observation

/// A fully-resolved request + summary of its response. Enough to re-send it exactly, even outside a collection.
struct HistoryEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var name: String
    var method: String
    var url: String
    var headers: [[String]]
    var body: String?
    var status: Int?
    var error: String?
    var duration: TimeInterval
    var size: Int
    var contentType: String
    /// First 256 KB of the response body, for "Copy Response".
    var responsePreview: String?
    var requestFile: String?
    var collectionRoot: String?
    var environment: String?

    var urlRequest: URLRequest? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 60)
        r.httpMethod = method
        for h in headers where h.count == 2 { r.addValue(h[1], forHTTPHeaderField: h[0]) }
        if let body { r.httpBody = Data(body.utf8) }
        return r
    }

    var curl: String {
        guard let r = urlRequest else { return "curl '\(url)'" }
        return HTTPRunner.curl(.init(request: r))
    }

    var isSuccess: Bool { error == nil && (200..<400).contains(status ?? 0) }

    /// Host + path, for compact display.
    var shortURL: String {
        guard let c = URLComponents(string: url) else { return url }
        return (c.host ?? "") + c.path + (c.query.map { "?" + $0 } ?? "")
    }
}

@Observable
final class HistoryStore {
    private(set) var entries: [HistoryEntry] = []
    private let limit = 2000

    init() {
        entries = Store.shared.history(limit: limit)
    }

    func add(_ e: HistoryEntry) {
        entries.insert(e, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        Store.shared.addHistory(e, keep: limit)
    }

    func remove(_ ids: Set<UUID>) {
        entries.removeAll { ids.contains($0.id) }
        Store.shared.deleteHistory(ids)
    }

    func clear() {
        entries = []
        Store.shared.clearHistory()
    }

    static func entry(name: String, request r: URLRequest, response: HTTPResponse,
                      requestFile: URL? = nil, collection: PingCollection? = nil) -> HistoryEntry {
        let body = r.httpBody.flatMap { String(data: $0, encoding: .utf8) }
        let preview = response.error == nil ? String(decoding: response.body.prefix(256 * 1024), as: UTF8.self) : nil
        return HistoryEntry(
            name: name,
            method: r.httpMethod ?? "GET",
            url: r.url?.absoluteString ?? "",
            headers: (r.allHTTPHeaderFields ?? [:]).sorted { $0.key < $1.key }.map { [$0.key, $0.value] },
            body: body,
            status: response.error == nil ? response.status : nil,
            error: response.error,
            duration: response.duration,
            size: response.body.count,
            contentType: response.contentType,
            responsePreview: preview,
            requestFile: requestFile?.path,
            collectionRoot: collection?.root.path,
            environment: collection?.selectedEnvironmentName
        )
    }
}
