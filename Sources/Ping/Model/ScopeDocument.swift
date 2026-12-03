import Foundation
import Observation
import Yams

/// Editable `ping.yml` / `opencollection.yml` (collection) or `folder.yml` (folder): shared headers, auth, vars and scripts.
@Observable
final class ScopeDocument {
    let url: URL
    let isCollection: Bool
    var name: String
    var headers: [KV]
    var vars: [KV]
    var authMode: String
    var bearerToken: String
    var basicUser: String
    var basicPass: String
    var scripts: Scripts
    private var doc: Node
    private var saved = ""
    private var originalText = ""

    /// `dir` is the collection root or a folder inside it.
    init(dir: URL, collection: PingCollection) {
        isCollection = dir.path == collection.root.path
        url = isCollection ? collection.markerURL : dir.appendingPathComponent("folder.yml")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        originalText = text
        let d = YAMLFile.load(text)
        doc = d
        name = d.get(path: ["info", "name"])?.text ?? dir.lastPathComponent
        let r = d[key: "request"]
        headers = [KV](yaml: r?[key: "headers"])
        vars = [KV](yaml: r?[key: "variables"])
        let auth = AuthConfig(yaml: r?[key: "auth"], whenMissing: isCollection ? "none" : "inherit")
        authMode = auth.mode
        bearerToken = auth.bearerToken
        basicUser = auth.basicUser
        basicPass = auth.basicPass
        scripts = Scripts(yaml: r?[key: "scripts"])
        saved = serialize()
    }

    var isDirty: Bool { serialize() != saved }

    func serialize() -> String {
        var d = doc
        d.set(path: ["info", "name"], .str(name, keeping: d.get(path: ["info", "name"])))
        if !isCollection, d.get(path: ["info", "type"]) == nil { d.set(path: ["info", "type"], .str("folder")) }
        var r = d[key: "request"] ?? .map
        r.set("headers", headers.yaml())
        r.set("variables", vars.yaml())
        var auth = AuthConfig(mode: authMode)
        auth.bearerToken = bearerToken; auth.basicUser = basicUser; auth.basicPass = basicPass
        // Folders default to inherit; only write auth when it says something.
        let original = r[key: "auth"]
        if !isCollection && authMode == "inherit" {
            // Inherit is the folder default: keep an explicit `auth: inherit` if the file had one, else omit.
            r.set("auth", original?.text == "inherit" ? original : nil)
        } else {
            r.set("auth", auth.yaml(original: original))
        }
        r.set("scripts", scripts.yaml(original: r[key: "scripts"]))
        d.set("request", r.mapping?.isEmpty == false ? r : nil)
        return YAMLFile.dump(d, like: originalText)
    }

    func save() throws {
        let text = serialize()
        try text.write(to: url, atomically: true, encoding: .utf8)
        doc = YAMLFile.load(text)
        originalText = text
        saved = text
    }
}
