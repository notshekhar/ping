import AppKit
import Observation
import SwiftUI

@Observable
final class AppState {
    static let shared = AppState()
    var collections: [PingCollection] = []
    /// The active tab's request file (or a folder/collection the user clicked).
    var selection: URL? {
        didSet {
            guard let selection, selection != oldValue else { return }
            if selection.pathExtension == "yml" || selection.pathExtension == "yaml" {
                if !tabs.contains(where: { $0.path == selection.path }) {
                    // Open next to the current tab, like a browser.
                    let at = oldValue.flatMap { o in tabs.firstIndex { $0.path == o.path } }.map { $0 + 1 } ?? tabs.count
                    tabs.insert(selection, at: min(at, tabs.count))
                }
                Store.shared.set("activeTab", selection.path)
            }
        }
    }

    /// Open request tabs, in order. Persisted to ~/.ping/ping.db.
    var tabs: [URL] = [] {
        didSet { Store.shared.setPaths("tabs", tabs.map(\.path)) }
    }
    var errorMessage: String?
    var linkPreview: LinkPreview?
    var showEnvironmentEditor = false
    var showQuickOpen = false
    /// The collection/folder runner shown in the Runner window.
    var runner: RunnerState?
    /// Collection or folder settings being edited in a sheet.
    var scopeEditing: ScopeEdit?

    /// Mock servers, one per collection (by root path). Created on first use.
    var mocks: [String: MockServer] = [:]
    /// Collection shown in the Mock Server window.
    var mockTarget: PingCollection?

    func mock(for c: PingCollection) -> MockServer {
        if let m = mocks[c.root.path] { return m }
        let m = MockServer(collection: c)
        m.recorded = { [weak self] file in
            self?.history.entries.first { $0.requestFile == file.path && $0.error == nil && $0.status != nil && $0.responsePreview != nil }
        }
        mocks[c.root.path] = m
        return m
    }

    /// A running mock for this collection, if any.
    func runningMock(for c: PingCollection) -> MockServer? {
        mocks[c.root.path].flatMap { $0.isRunning ? $0 : nil }
    }

    struct ScopeEdit: Identifiable {
        let doc: ScopeDocument
        let collection: PingCollection
        var id: URL { doc.url }
    }

    func editSettings(of dir: URL, in c: PingCollection) {
        scopeEditing = ScopeEdit(doc: ScopeDocument(dir: dir, collection: c), collection: c)
    }

    // ⌘P index, rebuilt only when a collection's tree changes.
    @ObservationIgnored private var searchIndexCache: [SearchItem] = []
    @ObservationIgnored private var searchIndexKey = ""

    func quickSearchIndex() -> [SearchItem] {
        let key = collections.map { "\($0.root.path)#\($0.version)" }.joined(separator: "|")
        if key != searchIndexKey {
            searchIndexCache = QuickSearch.index(collections)
            searchIndexKey = key
        }
        return searchIndexCache
    }
    /// Collection whose environments the sheet edits (defaults to the active one).
    var environmentTarget: PingCollection?
    /// Collapsed collections / folders in the sidebar, by path.
    var collapsed: Set<String> = Store.shared.stringSet("collapsed") {
        didSet { Store.shared.set("collapsed", collapsed) }
    }

    /// While filtering, folders start expanded and collapse independently of the normal state.
    var filterActive = false
    var searchCollapsed: Set<String> = []

    func isExpanded(_ path: String) -> Bool {
        filterActive ? !searchCollapsed.contains(path) : !collapsed.contains(path)
    }

    func toggleExpanded(_ path: String) {
        if filterActive { searchCollapsed.formSymmetricDifference([path]) } else { collapsed.formSymmetricDifference([path]) }
    }

    /// Expand or collapse every folder in a collection (or in all collections when nil).
    func setAllFolders(expanded: Bool, in collection: PingCollection? = nil) {
        var paths: [String] = []
        func walk(_ nodes: [TreeNode]) {
            for n in nodes where n.kind == .folder { paths.append(n.id.path); walk(n.children ?? []) }
        }
        for c in collection.map({ [$0] }) ?? collections {
            walk(c.nodes)
            if collection == nil { paths.append(c.root.path) }
        }
        if filterActive {
            if expanded { searchCollapsed.subtract(paths) } else { searchCollapsed.formUnion(paths) }
        } else {
            if expanded { collapsed.subtract(paths) } else { collapsed.formUnion(paths) }
        }
        if let c = collection, expanded { collapsed.remove(c.root.path); searchCollapsed.remove(c.root.path) }
    }

    var splitRatio: CGFloat = CGFloat(Store.shared.double("splitRatio") ?? 0.5) {
        didSet { Store.shared.set("splitRatio", Double(splitRatio)) }
    }

    var sidebarWidth: CGFloat = CGFloat(Store.shared.double("sidebarWidth") ?? 270) {
        didSet { Store.shared.set("sidebarWidth", Double(sidebarWidth)) }
    }

    var showTerminal = Store.shared.bool("showTerminal") ?? false {
        didSet { Store.shared.set("showTerminal", showTerminal) }
    }
    var terminalHeight: CGFloat = CGFloat(Store.shared.double("terminalHeight") ?? 260) {
        didSet { Store.shared.set("terminalHeight", Double(terminalHeight)) }
    }

    func editEnvironments(of c: PingCollection) {
        environmentTarget = c
        showEnvironmentEditor = true
    }
    let history = HistoryStore()
    /// Requests in flight from the menu bar (quick ping / re-send).
    var menuBarInFlight = 0
    var lastQuickResult: HistoryEntry?

    /// Requests in flight from the main window.
    var windowInFlight = 0
    var inFlightCount: Int { menuBarInFlight + windowInFlight }


    init() {
        let paths = Store.shared.paths("collections")
        for p in paths { try? addCollection(URL(fileURLWithPath: p), persist: false) }
        // Restore tabs; the active one is selected once its collection finishes loading.
        tabs = Store.shared.paths("tabs").map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if let active = Store.shared.string("activeTab"), FileManager.default.fileExists(atPath: active) {
            pendingSelection = URL(fileURLWithPath: active)
        }
    }

    // MARK: Tabs

    func closeTab(_ url: URL) {
        guard let i = tabs.firstIndex(where: { $0.path == url.path }) else { return }
        if let r = request(at: url), r.isDirty, !confirmDiscard(r) { return }
        tabs.remove(at: i)
        if selection?.path == url.path {
            selection = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)]
            if selection == nil { Store.shared.set("activeTab", nil) }
        }
    }

    func closeTabs(_ urls: [URL]) { urls.forEach(closeTab) }

    func closeOtherTabs(_ keep: URL) { closeTabs(tabs.filter { $0.path != keep.path }) }

    func closeTabsToRight(of url: URL) {
        guard let i = tabs.firstIndex(where: { $0.path == url.path }) else { return }
        closeTabs(Array(tabs[(i + 1)...]))
    }

    func selectTab(offset: Int) {
        guard !tabs.isEmpty else { return }
        let i = selection.flatMap { s in tabs.firstIndex { $0.path == s.path } } ?? 0
        selection = tabs[(i + offset + tabs.count) % tabs.count]
    }

    func selectTab(number n: Int) {
        guard !tabs.isEmpty else { return }
        selection = n >= 9 ? tabs.last : tabs[min(n - 1, tabs.count - 1)]
    }

    func moveTab(_ url: URL, before target: URL) {
        guard let from = tabs.firstIndex(where: { $0.path == url.path }),
              var to = tabs.firstIndex(where: { $0.path == target.path }), from != to else { return }
        let item = tabs.remove(at: from)
        if from < to { to -= 1 }
        tabs.insert(item, at: to)
    }

    func request(at url: URL) -> PingRequest? {
        for c in collections { if let r = c.node(for: url)?.request { return r } }
        return nil
    }

    /// "Save changes?" for a dirty tab. Returns false if the user cancelled.
    private func confirmDiscard(_ r: PingRequest) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(r.name)”?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let c = collections.first(where: { $0.node(for: r.fileURL) != nil }) { run { _ = try c.save(r) } }
            return true
        case .alertSecondButtonReturn:
            try? r.revert()
            return true
        default:
            return false
        }
    }

    /// Open a request file or any folder (Finder "Open With", `open -a Ping`, drag onto the Dock icon).
    /// A request file opens the nearest enclosing collection, or its own folder if there is none.
    func open(_ url: URL) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if isDir.boolValue { run { try addCollection(url) }; return }
        var dir = url.deletingLastPathComponent()
        while dir.path != "/", !PingCollection.isCollection(dir) { dir = dir.deletingLastPathComponent() }
        if dir.path == "/" { dir = url.deletingLastPathComponent() }
        run { try addCollection(dir) }
        if let id = collections.lazy.compactMap({ $0.node(for: url)?.id }).first {
            selection = id
        } else {
            pendingSelection = url // collection still loading; picked up in onLoad
        }
    }

    /// A file asked to be opened before its collection finished loading.
    var pendingSelection: URL?

    private func resolvePendingSelection() {
        guard let url = pendingSelection,
              let id = collections.lazy.compactMap({ $0.node(for: url)?.id }).first else { return }
        selection = id
        pendingSelection = nil
    }

    // MARK: Lookup

    var selectedRequest: (PingCollection, PingRequest)? {
        guard let selection else { return nil }
        for c in collections { if let r = c.node(for: selection)?.request { return (c, r) } }
        return nil
    }

    var activeCollection: PingCollection? {
        if let s = selectedRequest { return s.0 }
        guard let selection else { return collections.first }
        return collections.first { selection.path.hasPrefix($0.root.path) } ?? collections.first
    }

    // MARK: Collections

    func openCollectionPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Open Collection"
        panel.message = "Choose any folder. Ping keeps each request as a .yml file inside it."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { run { try self.addCollection(url) } }
    }

    func createCollectionPanel() {
        let panel = NSSavePanel()
        panel.prompt = "Create"
        panel.nameFieldStringValue = "My Collection"
        panel.message = "Choose where to create the new collection folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try self.addCollection(url)
        }
    }

    func addCollection(_ url: URL, persist: Bool = true) throws {
        let url = url.canonical
        guard !collections.contains(where: { $0.root == url }) else { return }
        let c = try PingCollection(root: url)
        c.onLoad = { [weak self] in self?.resolvePendingSelection() }
        c.startWatching()
        collections.append(c)
        if persist { saveOpenList() }
    }

    func close(_ c: PingCollection) {
        mocks.removeValue(forKey: c.root.path)?.stop()
        c.stopWatching()
        tabs.removeAll { $0.path.hasPrefix(c.root.path + "/") }
        if let s = selection, s.path.hasPrefix(c.root.path + "/") { selection = tabs.first }
        collections.removeAll { $0.root == c.root }
        saveOpenList()
    }

    private func saveOpenList() {
        Store.shared.setPaths("collections", collections.map(\.root.path))
    }

    // MARK: Actions

    func run(_ f: () throws -> Void) {
        do { try f() } catch { errorMessage = error.localizedDescription }
    }

    func saveSelected() {
        guard let (c, r) = selectedRequest else { return }
        run {
            let old = r.fileURL
            let new = try c.save(r)
            if new.path != old.path, let i = tabs.firstIndex(where: { $0.path == old.path }) { tabs[i] = new }
            selection = new
        }
    }

    func send() {
        guard let (c, r) = selectedRequest else { return }
        if r.isSocket {
            if let s = r.socket, s.isOpen { sendSocketMessage(r.socketDraft, on: r, in: c) } else { toggleSocket(r, in: c) }
            return
        }
        send(r, in: c)
    }

    /// The collection a request file belongs to.
    func collection(for r: PingRequest) -> PingCollection? {
        collections.first { r.fileURL.path.hasPrefix($0.root.path + "/") }
    }

    /// Sends any request (with its scripts, environment and auth). Used by the window and the menu bar.
    func send(_ r: PingRequest, in c: PingCollection, done: ((HTTPResponse) -> Void)? = nil) {
        guard r.isSupported else { return }
        if r.isSending { r.task?.cancel(); return }
        r.isSending = true
        r.stream = nil
        windowInFlight += 1
        r.task = Task { @MainActor in
            let result = await RequestPipeline.run(r, in: c)
            let resp = result.response
            let doc = await Task.detached(priority: .userInitiated) { ResponseDocument(response: resp) }.value
            r.responseDoc = doc
            r.response = resp
            r.scriptReport = result.report.isEmpty ? nil : result.report
            r.isSending = false
            windowInFlight -= 1
            if let sent = result.request, resp.error != "Request cancelled" {
                history.add(HistoryStore.entry(name: r.name, request: sent, response: resp, requestFile: r.fileURL, collection: c))
            }
            done?(resp)
        }
    }

    // MARK: WebSocket / UDP

    /// Connects (or disconnects) a WebSocket / UDP request.
    func toggleSocket(_ r: PingRequest, in c: PingCollection) {
        if let s = r.socket, s.isActive { s.close(); return }
        run {
            let mock = runningMock(for: c).flatMap { $0.routeApp ? $0 : nil }
            if r.type == "udp" {
                let resolved = VariableResolver(request: r, collection: c).interpolate(r.url).trimmingCharacters(in: .whitespaces)
                var str = resolved.contains("://") ? resolved : "udp://" + resolved
                if let m = mock, var comps = URLComponents(string: str) { comps.host = "127.0.0.1"; comps.port = m.port; str = comps.string ?? str }
                guard let u = URLComponents(string: str), let host = u.host, !host.isEmpty, let port = u.port, (1...65535).contains(port) else {
                    throw PingError.message("Use host:port, e.g. udp://127.0.0.1:9000")
                }
                r.socket = SocketSession.udp(host: host, port: UInt16(port))
            } else {
                var prepared = try HTTPRunner.prepare(r, in: c)
                if let m = mock, let u = prepared.request.url, let mocked = m.rewrite(u) { prepared.request.url = mocked }
                r.socket = SocketSession.websocket(prepared.request, socketIO: r.socketIO)
            }
        }
    }

    /// Sends a message on the request's open connection (`{{vars}}` filled in).
    func sendSocketMessage(_ m: SocketMessage, on r: PingRequest, in c: PingCollection) {
        guard let s = r.socket, s.isOpen else { return }
        let i = VariableResolver(request: r, collection: c).interpolate
        if let err = s.send(type: m.type, text: i(m.data), event: i(m.event)) { errorMessage = err }
    }

    func copyCurl() { copy(.curl) }

    /// Copy the selected (or given) request as code, with variables, auth and path params resolved.
    func copy(_ kind: CodeExport, request: PingRequest? = nil) {
        guard let r = request ?? selectedRequest?.1, let c = collection(for: r) else { return }
        run {
            let p = try HTTPRunner.prepare(r, in: c)
            copy(kind.render(p.request))
        }
    }

    // MARK: Menu bar actions

    /// Fire a one-off request (from the menu bar's quick box). `{{vars}}` resolve against the active collection's environment.
    func quickPing(method: String, url raw: String) {
        var url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        if let c = activeCollection {
            let scratch = PingRequest(fileURL: c.root.appendingPathComponent(".ping-quick.yml"), text: "")
            url = VariableResolver(request: scratch, collection: c).interpolate(url)
        }
        if !url.contains("://") { url = "https://" + url }
        guard let u = URL(string: url) ?? url.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:)) else {
            lastQuickResult = HistoryEntry(name: "Quick Ping", method: method, url: url, headers: [], status: nil,
                                           error: "Invalid URL", duration: 0, size: 0, contentType: "")
            return
        }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 30)
        r.httpMethod = method
        fire(r, name: "Quick Ping") { self.lastQuickResult = $0 }
    }

    func resend(_ e: HistoryEntry) {
        guard let r = e.urlRequest else { return }
        fire(r, name: e.name, requestFile: e.requestFile, collectionRoot: e.collectionRoot, environment: e.environment) { _ in }
    }

    private func fire(_ r: URLRequest, name: String, requestFile: String? = nil, collectionRoot: String? = nil,
                      environment: String? = nil, done: @escaping (HistoryEntry) -> Void) {
        menuBarInFlight += 1
        Task { @MainActor in
            let resp = await HTTPRunner.send(.init(request: r))
            var entry = HistoryStore.entry(name: name, request: r, response: resp)
            entry.requestFile = requestFile
            entry.collectionRoot = collectionRoot
            entry.environment = environment
            history.add(entry)
            menuBarInFlight -= 1
            done(entry)
        }
    }

    /// Select the request a history entry came from, opening its collection if needed. Returns false if it's gone.
    @discardableResult
    func reveal(_ e: HistoryEntry) -> Bool {
        guard let file = e.requestFile.map(URL.init(fileURLWithPath:)) else { return false }
        if let root = e.collectionRoot, !collections.contains(where: { $0.root.path == root }) {
            try? addCollection(URL(fileURLWithPath: root))
        }
        guard collections.contains(where: { $0.node(for: file) != nil }) else { return false }
        selection = file
        return true
    }

    /// Set a variable from a hover popover: into the selected environment (saved to disk), else the request's vars.
    func setVariable(_ name: String, _ value: String, request: PingRequest, collection: PingCollection) {
        if let env = collection.selectedEnvironment {
            if let i = env.vars.firstIndex(where: { $0.key == name }) {
                env.vars[i].value = value
                env.vars[i].enabled = true
            } else {
                env.vars.append(KV(key: name, value: value))
            }
            run { try env.save() }
        } else if let i = request.vars.firstIndex(where: { $0.key == name }) {
            request.vars[i].value = value
            request.vars[i].enabled = true
        } else {
            request.vars.append(KV(key: name, value: value))
        }
    }

    func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
