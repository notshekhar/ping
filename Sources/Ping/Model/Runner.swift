import Foundation
import Observation

/// Runs every request in a collection or folder in order (Bruno's Collection Runner).
@Observable
final class RunnerState: Identifiable {
    enum Status: Equatable { case pending, running, passed, failed, skipped, error }

    @Observable
    final class Item: Identifiable {
        let request: PingRequest
        let relPath: String
        var include = true
        var status: Status = .pending
        var response: HTTPResponse?
        var doc: ResponseDocument?
        var report: ScriptReport?
        var id: URL { request.fileURL }
        init(request: PingRequest, relPath: String) { self.request = request; self.relPath = relPath }
    }

    let id = UUID()
    let collection: PingCollection
    let scope: URL
    let title: String
    var items: [Item]
    var isRunning = false
    var stopOnFailure = false
    var delayMs = 0
    var startedAt: Date?
    var finishedAt: Date?
    var selected: URL?
    private var task: Task<Void, Never>?

    /// `scope` is the collection root or a folder; requests are taken in sidebar order.
    init(collection: PingCollection, scope: URL) {
        self.collection = collection
        self.scope = scope
        let node = scope.path == collection.root.path ? nil : collection.node(for: scope)
        title = node?.name ?? collection.name
        var list: [Item] = []
        func walk(_ nodes: [TreeNode]) {
            for n in nodes {
                if let r = n.request, r.isSupported {
                    list.append(Item(request: r, relPath: String(r.fileURL.path.dropFirst(collection.root.path.count + 1))))
                } else { walk(n.children ?? []) }
            }
        }
        walk(node?.children ?? collection.nodes)
        items = list
    }

    var included: [Item] { items.filter(\.include) }
    var passed: Int { items.filter { $0.status == .passed }.count }
    var failed: Int { items.filter { $0.status == .failed || $0.status == .error }.count }
    var done: Int { items.filter { [.passed, .failed, .error, .skipped].contains($0.status) }.count }
    var totalTime: TimeInterval { (finishedAt ?? Date()).timeIntervalSince(startedAt ?? Date()) }

    @MainActor
    func start(history: HistoryStore) {
        guard !isRunning else { return }
        for i in items { i.status = .pending; i.response = nil; i.report = nil; i.doc = nil }
        isRunning = true
        startedAt = Date(); finishedAt = nil
        task = Task { @MainActor in
            for item in included {
                if Task.isCancelled { break }
                item.status = .running
                selected = selected ?? item.id
                let result = await RequestPipeline.run(item.request, in: collection)
                item.response = result.response
                item.report = result.report
                item.doc = await Task.detached(priority: .userInitiated) { ResponseDocument(response: result.response) }.value
                if result.response.error?.hasPrefix("Skipped") == true {
                    item.status = .skipped
                } else if result.response.error != nil {
                    item.status = .error
                } else if result.report.failed > 0 || result.response.status >= 400 {
                    item.status = .failed
                } else {
                    item.status = .passed
                }
                if let sent = result.request {
                    history.add(HistoryStore.entry(name: item.request.name, request: sent, response: result.response,
                                                   requestFile: item.request.fileURL, collection: collection))
                }
                if stopOnFailure, item.status == .failed || item.status == .error { break }
                if result.stop { break }
                if delayMs > 0 { try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000) }
            }
            for i in items where i.status == .pending && i.include { i.status = .skipped }
            finishedAt = Date()
            isRunning = false
        }
    }

    func stop() {
        task?.cancel()
        isRunning = false
        finishedAt = Date()
    }
}
