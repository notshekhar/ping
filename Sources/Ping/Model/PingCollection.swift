import Foundation
import Observation
import Yams

extension URL {
    /// Symlink-resolved, standardized file URL: `/tmp/x` and `/private/tmp/x` compare equal.
    var canonical: URL { standardizedFileURL.resolvingSymlinksInPath() }
}

enum PingError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}

/// A folder on disk. Layout:
///
///     my-api/
///       ping.yml              collection name + shared headers/auth/variables
///       .env                  {{process.env.X}}
///       environments/*.yml
///       users/
///         folder.yml          optional: folder name, order, shared headers/auth/variables
///         create-user.yml     one request per file
@Observable
final class PingCollection: Identifiable {
    static let markerFiles = ["ping.yml", "opencollection.yml"]
    private static let reserved: Set<String> = ["ping.yml", "opencollection.yml", "folder.yml"]
    private static let skippedDirs: Set<String> = [
        "environments", "node_modules", ".git", "build", ".build", "dist", "target", "vendor", "Pods",
        "DerivedData", "__pycache__", ".venv", "venv", ".next", ".cache", "coverage",
    ]

    let root: URL
    var name: String
    var nodes: [TreeNode] = []
    var environments: [PingEnvironment] = []
    var selectedEnvironmentName: String? {
        didSet { Store.shared.set("env:" + root.path, selectedEnvironmentName) }
    }
    var settings = ScopeSettings()
    var dotenv: [String: String] = [:]
    /// `bru.setVar` values. Session-only, highest precedence, shared by every request in the collection.
    var runtimeVars: [String: String] = [:]
    /// Keeps request objects (and their unsaved edits) alive across tree reloads.
    private var cache: [URL: PingRequest] = [:]
    private var folderSettings: [String: ScopeSettings] = [:]
    private var index: [String: TreeNode] = [:]
    private(set) var requestCount = 0
    var isLoading = false
    /// Bumped every time the tree is rebuilt; used to invalidate caches (e.g. the ⌘P index).
    private(set) var version = 0
    /// Called on the main thread each time a scan has been applied.
    var onLoad: (() -> Void)?
    private var watcher: DirectoryWatcher?
    private var pendingChanges: Set<String> = []
    private var refreshScheduled = false
    private var refreshInFlight = false

    var id: URL { root }

    var selectedEnvironment: PingEnvironment? {
        environments.first { $0.name == selectedEnvironmentName }
    }

    var markerURL: URL {
        Self.markerFiles.map { root.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) } ?? root.appendingPathComponent("ping.yml")
    }

    /// Opens any folder. If it has no `ping.yml` yet, one is created.
    init(root: URL) throws {
        let root = root.canonical
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw PingError.message("\(root.lastPathComponent) isn't a folder.")
        }
        self.root = root
        name = root.lastPathComponent
        selectedEnvironmentName = Store.shared.string("env:" + root.path)
        if !FileManager.default.fileExists(atPath: markerURL.path) {
            var d = Node.map
            d.set(path: ["info", "name"], .str(root.lastPathComponent))
            try YAMLFile.dump(d).write(to: markerURL, atomically: true, encoding: .utf8)
        }
        name = YAMLFile.load((try? String(contentsOf: markerURL, encoding: .utf8)) ?? "").get(path: ["info", "name"])?.text ?? name
        reloadInBackground()
    }

    static func isCollection(_ dir: URL) -> Bool {
        markerFiles.contains { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    /// Synchronous reload, used after file operations so the tree is current immediately.
    func reload() {
        apply(Self.scan(root: root, markerURL: markerURL, cache: cache, environments: environments))
    }

    /// Initial / manual reload: scans and parses on a background queue, then swaps the tree in.
    func reloadInBackground() {
        isLoading = true
        let (root, marker, cache, envs) = (root, markerURL, cache, environments)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.scan(root: root, markerURL: marker, cache: cache, environments: envs)
            DispatchQueue.main.async {
                self.apply(result)
                self.isLoading = false
            }
        }
    }

    func startWatching() {
        guard watcher == nil else { return }
        let realRoot = Self.realPath(root.path)
        watcher = DirectoryWatcher(path: realRoot) { [weak self] paths in
            guard let self else { return }
            self.filesChanged(paths.map { $0.hasPrefix(realRoot) ? self.root.path + $0.dropFirst(realRoot.count) : $0 })
        }
        watcher?.start()
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func stopWatching() {
        watcher?.stop()
        watcher = nil
    }

    private func filesChanged(_ paths: [String]) {
        let relevant = paths.filter(isWatched)
        guard !relevant.isEmpty else { return }
        pendingChanges.formUnion(relevant)
        scheduleRefresh()
    }

    private func isWatched(_ path: String) -> Bool {
        let rootPath = root.path
        if path == rootPath { return true }
        guard path.hasPrefix(rootPath + "/") else { return false }
        let parts = path.dropFirst(rootPath.count + 1).split(separator: "/").map(String.init)
        guard let last = parts.last else { return true }
        if parts == [".env"] { return true }
        if parts.first == "environments" { return parts.count == 1 || ["yml", "yaml"].contains((last as NSString).pathExtension) }
        guard parts.count <= Self.maxDepth + 1,
              !parts.contains(where: { $0.hasPrefix(".") || Self.skippedDirs.contains($0) }) else { return false }
        let ext = (last as NSString).pathExtension
        return ext.isEmpty || ext == "yml" || ext == "yaml"
    }

    private func scheduleRefresh() {
        guard !refreshScheduled, !refreshInFlight else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.refreshFromDisk() }
    }

    private func refreshFromDisk() {
        refreshScheduled = false
        let changed = pendingChanges
        pendingChanges = []
        guard !changed.isEmpty else { return }
        refreshInFlight = true

        var requests: [(String, PingRequest)] = []
        var envs: [(String, PingEnvironment)] = []
        var structural = false
        for path in changed {
            if let r = index[path]?.request {
                requests.append((path, r))
            } else if let e = environments.first(where: { $0.fileURL.path == path }) {
                envs.append((path, e))
            } else {
                structural = true
            }
        }
        let requestURLs = requests.map { ($0.0, $0.1.fileURL) }
        let envPaths = envs.map(\.0)

        DispatchQueue.global(qos: .userInitiated).async {
            var fresh: [String: PingRequest] = [:]
            var envTexts: [String: String] = [:]
            var missing = false
            for (path, url) in requestURLs {
                guard let t = try? String(contentsOfFile: path, encoding: .utf8), Self.looksLikeRequest(t) else { missing = true; continue }
                fresh[path] = PingRequest(fileURL: url, text: t)
            }
            for path in envPaths {
                guard let t = try? String(contentsOfFile: path, encoding: .utf8) else { missing = true; continue }
                envTexts[path] = t
            }
            DispatchQueue.main.async {
                var rescan = structural || missing
                for (path, r) in requests {
                    guard let f = fresh[path] else { continue }
                    let oldSeq = r.seq
                    guard r.adoptDiskChanges(f) else { continue }
                    if r.seq != oldSeq { rescan = true }
                    self.index[path]?.name = r.name
                }
                for (path, e) in envs {
                    if let t = envTexts[path] { _ = e.adoptDiskChanges(t) }
                }
                if rescan { self.rescanQuietly() } else { self.finishRefresh() }
            }
        }
    }

    private func rescanQuietly() {
        let (root, marker, cache, envs, startVersion) = (root, markerURL, cache, environments, version)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.scan(root: root, markerURL: marker, cache: cache, environments: envs)
            DispatchQueue.main.async {
                if self.version == startVersion {
                    self.apply(result)
                    self.finishRefresh()
                } else {
                    self.rescanQuietly()
                }
            }
        }
    }

    private func finishRefresh() {
        refreshInFlight = false
        if !pendingChanges.isEmpty { scheduleRefresh() }
    }

    struct ScanResult {
        var name: String
        var settings: ScopeSettings
        var dotenv: [String: String]
        var environments: [PingEnvironment]
        var nodes: [TreeNode]
        var folderSettings: [String: ScopeSettings]
        var cache: [URL: PingRequest]
        var index: [String: TreeNode]
        var requestCount: Int
    }

    private func apply(_ r: ScanResult) {
        name = r.name
        settings = r.settings
        dotenv = r.dotenv
        environments = r.environments
        folderSettings = r.folderSettings
        cache = r.cache
        index = r.index
        requestCount = r.requestCount
        nodes = r.nodes
        version += 1
        onLoad?()
    }

    private static let maxDepth = 12

    /// Walks the folder, then parses every request file in parallel.
    static func scan(root: URL, markerURL: URL, cache old: [URL: PingRequest], environments oldEnvs: [PingEnvironment]) -> ScanResult {
        let fm = FileManager.default
        let doc = YAMLFile.load((try? String(contentsOf: markerURL, encoding: .utf8)) ?? "")
        let name = doc.get(path: ["info", "name"])?.text ?? root.lastPathComponent

        let envDir = root.appendingPathComponent("environments")
        let envFiles = ((try? fm.contentsOfDirectory(atPath: envDir.path)) ?? []).map { envDir.appendingPathComponent($0) }
        let oldEnv = Dictionary(oldEnvs.map { ($0.fileURL.path, $0) }, uniquingKeysWith: { a, _ in a })
        let environments = envFiles.filter { ["yml", "yaml"].contains($0.pathExtension) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { url -> PingEnvironment? in
                if let existing = oldEnv[url.path] { return existing }
                guard let t = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return PingEnvironment(fileURL: url, text: t)
            }

        // 1. Walk directories (cheap), collecting folders and candidate request files.
        struct Dir { let url: URL; var name: String; var seq: Int; var files: [URL]; var subdirs: [Int]; var hasFolderFile = false }
        var dirs: [Dir] = []
        var folderSettings: [String: ScopeSettings] = [:]
        func walk(_ url: URL, depth: Int) -> Int {
            let idx = dirs.count
            dirs.append(Dir(url: url, name: url.lastPathComponent, seq: Int.max, files: [], subdirs: []))
            let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for raw in items {
                let isDir = (try? raw.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                // Rebuild from the parent so every path keeps the root's form (/tmp vs /private/tmp).
                let item = url.appendingPathComponent(raw.lastPathComponent, isDirectory: isDir)
                if isDir {
                    guard depth < maxDepth, !skippedDirs.contains(item.lastPathComponent) else { continue }
                    let child = walk(item, depth: depth + 1)
                    dirs[idx].subdirs.append(child)
                } else if item.lastPathComponent == "folder.yml", depth > 0 {
                    if let t = try? String(contentsOf: item, encoding: .utf8) {
                        let d = YAMLFile.load(t)
                        dirs[idx].name = d.get(path: ["info", "name"])?.text ?? dirs[idx].name
                        dirs[idx].seq = Int(d.get(path: ["info", "seq"])?.text ?? "") ?? Int.max
                        folderSettings[url.path] = ScopeSettings(doc: d)
                        dirs[idx].hasFolderFile = true
                    }
                } else if ["yml", "yaml"].contains(item.pathExtension), !reserved.contains(item.lastPathComponent) {
                    dirs[idx].files.append(item)
                }
            }
            return idx
        }
        _ = walk(root, depth: 0)

        // 2. Parse request files in parallel (reusing already-loaded requests, which may hold unsaved edits).
        let files = dirs.flatMap(\.files)
        var parsed = [PingRequest?](repeating: nil, count: files.count)
        parsed.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: files.count) { i in
                let url = files[i]
                if let c = old[url] { buf[i] = c; return }
                guard let t = try? String(contentsOf: url, encoding: .utf8), Self.looksLikeRequest(t) else { return }
                buf[i] = PingRequest(fileURL: url, text: t)
            }
        }
        let byURL = Dictionary(zip(files, parsed).compactMap { u, r in r.map { (u, $0) } }, uniquingKeysWith: { a, _ in a })

        // 3. Build the tree + index.
        var index: [String: TreeNode] = [:]
        var count = 0
        func build(_ i: Int) -> [TreeNode] {
            var out: [TreeNode] = dirs[i].subdirs.compactMap { j in
                let kids = build(j)
                // Folders holding only attachments (no requests, no folder.yml) stay out of the tree.
                guard !kids.isEmpty || dirs[j].hasFolderFile else { return nil }
                let node = TreeNode(id: dirs[j].url, name: dirs[j].name, kind: .folder, seq: dirs[j].seq, children: kids)
                index[node.id.path] = node
                return node
            }
            for f in dirs[i].files {
                guard let r = byURL[f] else { continue }
                let node = TreeNode(id: f, name: r.name, kind: .request, seq: r.seq == 0 ? Int.max : r.seq, request: r)
                index[f.path] = node
                count += 1
                out.append(node)
            }
            return out.sorted {
                if $0.kind != $1.kind { return $0.kind == .folder }
                if $0.seq != $1.seq { return $0.seq < $1.seq }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
        let nodes = build(0)

        return ScanResult(name: name, settings: ScopeSettings(doc: doc, defaultAuth: "none"),
                          dotenv: parseDotenv(root.appendingPathComponent(".env")), environments: environments,
                          nodes: nodes, folderSettings: folderSettings, cache: byURL, index: index, requestCount: count)
    }

    /// Fast pre-check so unrelated YAML (CI configs, k8s manifests…) is skipped without a full parse.
    private static func looksLikeRequest(_ text: String) -> Bool {
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).prefix(400) where !line.hasPrefix(" ") {
            if line.hasPrefix("http:") || line.hasPrefix("graphql:") || line.hasPrefix("grpc:") || line.hasPrefix("websocket:") || line.hasPrefix("udp:") { return true }
        }
        return false
    }

    func node(for id: URL) -> TreeNode? {
        index[id.path] ?? index[id.canonical.path]
    }

    /// Folder scopes from the request's parent up to (not including) the collection root, innermost first.
    func folderScopes(for request: PingRequest) -> [ScopeSettings] {
        var out: [ScopeSettings] = []
        var dir = request.fileURL.deletingLastPathComponent()
        let rootPath = root.path
        while dir.path.hasPrefix(rootPath), dir.path != rootPath {
            if let s = folderSettings[dir.path] { out.append(s) }
            dir = dir.deletingLastPathComponent()
        }
        return out
    }

    // MARK: File operations

    func save(_ request: PingRequest) throws -> URL {
        let previousName = request.savedName
        let text = request.serialize()
        try text.write(to: request.fileURL, atomically: true, encoding: .utf8)
        request.markSaved(text)

        // Rename the file only when the request was renamed *and* the file was named after the old name,
        // keeping the file's naming style (e.g. kebab-case stays kebab-case).
        let base = request.fileURL.deletingPathExtension().lastPathComponent
        let kebab = Self.kebab(previousName)
        var desired = request.fileURL
        if previousName != request.name {
            if base == Self.fileName(previousName) {
                desired = request.fileURL.deletingLastPathComponent().appendingPathComponent(Self.fileName(request.name)).appendingPathExtension(request.fileURL.pathExtension)
            } else if base == kebab, !kebab.isEmpty {
                desired = request.fileURL.deletingLastPathComponent().appendingPathComponent(Self.kebab(request.name)).appendingPathExtension(request.fileURL.pathExtension)
            }
        }
        if desired.path != request.fileURL.path, !FileManager.default.fileExists(atPath: desired.path) {
            try FileManager.default.moveItem(at: request.fileURL, to: desired)
            cache[request.fileURL] = nil
            request.fileURL = desired
            cache[desired] = request
            reload()
        } else if let n = node(for: request.fileURL) {
            n.name = request.name
        }
        return request.fileURL
    }

    func newRequest(in dir: URL, type: String = "http") throws -> URL {
        let fm = FileManager.default
        var n = 1, name: String, url: URL
        let base = ["websocket": "New WebSocket", "udp": "New UDP"][type] ?? "New Request"
        repeat {
            name = n == 1 ? base : "\(base) \(n)"
            url = dir.appendingPathComponent(Self.fileName(name)).appendingPathExtension("yml")
            n += 1
        } while fm.fileExists(atPath: url.path)
        let siblings = (try? fm.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".yml") && !Self.reserved.contains($0) }.count) ?? 0
        try PingRequest.template(name: name, seq: siblings + 1, type: type).write(to: url, atomically: true, encoding: .utf8)
        reload()
        return url
    }

    func newFolder(in dir: URL) throws {
        var n = 1, name: String, url: URL
        repeat {
            name = n == 1 ? "New Folder" : "New Folder \(n)"
            url = dir.appendingPathComponent(Self.fileName(name))
            n += 1
        } while FileManager.default.fileExists(atPath: url.path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        var d = Node.map
        d.set(path: ["info", "name"], .str(name))
        d.set(path: ["info", "type"], .str("folder"))
        try YAMLFile.dump(d).write(to: url.appendingPathComponent("folder.yml"), atomically: true, encoding: .utf8)
        reload()
    }

    func delete(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        cache[url] = nil
        reload()
    }

    func duplicate(_ request: PingRequest) throws -> URL {
        let dir = request.fileURL.deletingLastPathComponent()
        var n = 1, name: String, url: URL
        repeat {
            name = "\(request.name) copy\(n == 1 ? "" : " \(n)")"
            url = dir.appendingPathComponent(Self.fileName(name)).appendingPathExtension("yml")
            n += 1
        } while FileManager.default.fileExists(atPath: url.path)
        let copy = PingRequest(fileURL: url, text: request.serialize())
        copy.name = name
        copy.seq = request.seq + 1
        try copy.serialize().write(to: url, atomically: true, encoding: .utf8)
        reload()
        return url
    }

    func newEnvironment(named name: String) throws {
        let dir = root.appendingPathComponent("environments")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(Self.fileName(name)).appendingPathExtension("yml")
        guard !FileManager.default.fileExists(atPath: url.path) else { throw PingError.message("Environment “\(name)” already exists.") }
        var d = Node.map
        d.set("name", .str(name))
        try YAMLFile.dump(d).write(to: url, atomically: true, encoding: .utf8)
        reload()
        selectedEnvironmentName = name
    }

    /// "Create User" → "Create User" with filesystem-unsafe characters replaced.
    static func fileName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let s = name.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "Untitled" : s
    }

    /// "Get profile by ID" → "get-profile-by-id".
    static func kebab(_ name: String) -> String {
        name.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
    }

    static func parseDotenv(_ url: URL) -> [String: String] {
        guard let t = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for line in t.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            var k = String(l[..<eq]).trimmingCharacters(in: .whitespaces)
            if k.hasPrefix("export ") { k = String(k.dropFirst(7)) }
            var v = String(l[l.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if v.count >= 2, (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
                v = String(v.dropFirst().dropLast())
            }
            out[k] = v
        }
        return out
    }
}
