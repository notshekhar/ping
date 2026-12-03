import Foundation
import SQLite3

/// Ping's local state in `~/.ping/ping.db` (override with `PING_HOME`): open collections, tabs, UI layout,
/// per-collection environment, and request history. Everything needed to come back exactly where you left off.
final class Store {
    static let shared = Store()

    let directory: URL
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self) // SQLITE_TRANSIENT

    private init() {
        let home = ProcessInfo.processInfo.environment["PING_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ping", isDirectory: true)
        directory = home
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let path = home.appendingPathComponent("ping.db").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            NSLog("Ping: can't open \(path)")
            db = nil
            return
        }
        exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;")
        exec("""
        CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS collections (path TEXT PRIMARY KEY, position INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS tabs (path TEXT PRIMARY KEY, position INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS history (id TEXT PRIMARY KEY, date REAL NOT NULL, entry TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS history_date ON history(date DESC);
        """)
        migrateFromV1()
    }

    // MARK: Low level

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        var err: UnsafeMutablePointer<CChar>?
        let ok = sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK
        if let err { NSLog("Ping sqlite: \(String(cString: err))"); sqlite3_free(err) }
        return ok
    }

    private func run(_ sql: String, _ binds: [Any?] = [], row: ((OpaquePointer) -> Void)? = nil) {
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        for (i, v) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch v {
            case let s as String: sqlite3_bind_text(stmt, idx, s, -1, transient)
            case let n as Int: sqlite3_bind_int64(stmt, idx, Int64(n))
            case let d as Double: sqlite3_bind_double(stmt, idx, d)
            default: sqlite3_bind_null(stmt, idx)
            }
        }
        while sqlite3_step(stmt) == SQLITE_ROW { row?(stmt) }
    }

    private func text(_ stmt: OpaquePointer, _ col: Int32) -> String {
        sqlite3_column_text(stmt, col).map { String(cString: $0) } ?? ""
    }

    private func transaction(_ body: () -> Void) {
        exec("BEGIN")
        body()
        exec("COMMIT")
    }

    // MARK: Key / value

    func string(_ key: String) -> String? {
        var out: String?
        run("SELECT value FROM kv WHERE key = ?", [key]) { out = self.text($0, 0) }
        return out
    }

    func set(_ key: String, _ value: String?) {
        if let value { run("INSERT INTO kv(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [key, value]) }
        else { run("DELETE FROM kv WHERE key = ?", [key]) }
    }

    func double(_ key: String) -> Double? { string(key).flatMap(Double.init) }
    func set(_ key: String, _ value: Double) { set(key, String(value)) }
    func bool(_ key: String) -> Bool? { string(key).map { $0 == "1" } }
    func set(_ key: String, _ value: Bool) { set(key, value ? "1" : "0") }

    func stringSet(_ key: String) -> Set<String> {
        guard let s = string(key), let a = try? JSONDecoder().decode([String].self, from: Data(s.utf8)) else { return [] }
        return Set(a)
    }

    func set(_ key: String, _ value: Set<String>) {
        set(key, (try? JSONEncoder().encode(value.sorted())).map { String(decoding: $0, as: UTF8.self) })
    }

    // MARK: Ordered lists (collections, tabs)

    func paths(_ table: String) -> [String] {
        var out: [String] = []
        run("SELECT path FROM \(table) ORDER BY position") { out.append(self.text($0, 0)) }
        return out
    }

    func setPaths(_ table: String, _ paths: [String]) {
        transaction {
            run("DELETE FROM \(table)")
            for (i, p) in paths.enumerated() { run("INSERT OR IGNORE INTO \(table)(path, position) VALUES(?, ?)", [p, i]) }
        }
    }

    // MARK: History

    func history(limit: Int) -> [HistoryEntry] {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var out: [HistoryEntry] = []
        run("SELECT entry FROM history ORDER BY date DESC LIMIT ?", [limit]) { stmt in
            if let e = try? dec.decode(HistoryEntry.self, from: Data(self.text(stmt, 0).utf8)) { out.append(e) }
        }
        return out
    }

    func addHistory(_ e: HistoryEntry, keep: Int) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(e) else { return }
        run("INSERT OR REPLACE INTO history(id, date, entry) VALUES(?, ?, ?)", [e.id.uuidString, e.date.timeIntervalSince1970, String(decoding: data, as: UTF8.self)])
        run("DELETE FROM history WHERE id NOT IN (SELECT id FROM history ORDER BY date DESC LIMIT ?)", [keep])
    }

    func deleteHistory(_ ids: Set<UUID>) {
        transaction { for id in ids { run("DELETE FROM history WHERE id = ?", [id.uuidString]) } }
    }

    func clearHistory() { exec("DELETE FROM history") }

    // MARK: One-time import from the UserDefaults / history.json used before the database existed

    private func migrateFromV1() {
        guard string("migrated.v1") == nil else { return }
        let d = UserDefaults.standard
        if let open = d.stringArray(forKey: "openCollections") {
            setPaths("collections", open)
            for p in open { if let env = d.string(forKey: "env:" + p) { set("env:" + p, env) } }
        }
        if let collapsed = d.stringArray(forKey: "collapsed") { set("collapsed", Set(collapsed)) }
        if let w = d.object(forKey: "sidebarWidth") as? Double { set("sidebarWidth", w) }
        if let h = d.object(forKey: "terminalHeight") as? Double { set("terminalHeight", h) }
        let legacy = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ping/history.json")
        if let data = try? Data(contentsOf: legacy) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            for e in (try? dec.decode([HistoryEntry].self, from: data)) ?? [] { addHistory(e, keep: 5000) }
        }
        set("migrated.v1", "1")
    }
}
