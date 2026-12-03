import Foundation

/// VS Code-style fuzzy matcher: every query character must appear in order; matches at word starts,
/// after path separators, on camelCase humps and in consecutive runs score higher.
enum Fuzzy {
    struct Match { var score: Int; var indices: [Int] }

    private static let separators: Set<Character> = ["/", "\\", "-", "_", " ", ".", ":", "?", "&", "="]

    /// `text` and `lower` are the same string (lower is pre-lowercased for speed); `query` is lowercased.
    static func match(_ query: [Character], in text: [Character], lower: [Character]) -> Match? {
        guard !query.isEmpty else { return Match(score: 0, indices: []) }
        guard query.count <= lower.count else { return nil }
        // Quick reject: all characters present in order.
        var qi = 0
        for c in lower where c == query[qi] { qi += 1; if qi == query.count { break } }
        guard qi == query.count else { return nil }

        // Greedy forward pass that prefers word-start positions when the same character appears again soon.
        var indices: [Int] = []
        indices.reserveCapacity(query.count)
        var score = 0, ti = 0, prev = -2
        for q in query {
            var best = -1, bestBonus = -1
            var j = ti
            while j < lower.count {
                if lower[j] == q {
                    let bonus = boundaryBonus(text, j) + (j == prev + 1 ? 6 : 0)
                    if bonus > bestBonus { best = j; bestBonus = bonus }
                    if bonus >= 8 || j == prev + 1 { break } // can't do much better
                    if best >= 0, j - best > 12 { break }
                }
                j += 1
            }
            guard best >= 0 else { return nil }
            score += 10 + bestBonus - min(best - ti, 10)
            indices.append(best)
            prev = best
            ti = best + 1
        }
        // Shorter targets and earlier first matches rank higher.
        score -= min(lower.count / 8, 10)
        score -= min(indices.first ?? 0, 15) / 3
        return Match(score: score, indices: indices)
    }

    private static func boundaryBonus(_ t: [Character], _ i: Int) -> Int {
        if i == 0 { return 9 }
        let p = t[i - 1], c = t[i]
        if separators.contains(p) { return 8 }
        if p.isLowercase && c.isUppercase { return 7 }
        if p.isLetter != c.isLetter { return 3 }
        return 0
    }
}

/// One searchable request.
struct SearchItem {
    let url: URL
    let method: String
    let type: String
    /// Path relative to the collection, e.g. `user-service/user/get profile by phone.yml`.
    let relPath: String
    let collection: String
    let fileName: [Character]
    let fileLower: [Character]
    let path: [Character]
    let pathLower: [Character]
    let name: [Character]
    let nameLower: [Character]
    let urlLower: String
    let textLower: String // description + docs

    /// Where the file name starts inside `path`.
    var fileNameOffset: Int { path.count - fileName.count }
}

struct SearchResult: Identifiable {
    let item: SearchItem
    let score: Int
    /// Highlighted character indices within `item.path`.
    let pathHits: Set<Int>
    /// Why it matched, when it wasn't the path (e.g. "title", "url", "docs").
    let via: String?
    var id: String { item.url.path }
}

enum QuickSearch {
    static func index(_ collections: [PingCollection]) -> [SearchItem] {
        var out: [SearchItem] = []
        for c in collections {
            func walk(_ nodes: [TreeNode]) {
                for n in nodes {
                    if let r = n.request {
                        let rel = String(r.fileURL.path.dropFirst(c.root.path.count + 1))
                        let file = r.fileURL.lastPathComponent
                        let path = Array(c.name + "/" + rel)
                        out.append(SearchItem(
                            url: r.fileURL, method: r.method, type: r.type, relPath: rel, collection: c.name,
                            fileName: Array(file), fileLower: Array(file.lowercased()),
                            path: path, pathLower: Array(String(path).lowercased()),
                            name: Array(r.name), nameLower: Array(r.name.lowercased()),
                            urlLower: r.url.lowercased(),
                            textLower: (r.summary + "\n" + r.docs).lowercased()))
                    } else {
                        walk(n.children ?? [])
                    }
                }
            }
            walk(c.nodes)
        }
        return out
    }

    /// Every whitespace-separated term must match the path, title, URL or description/docs.
    static func search(_ query: String, in items: [SearchItem], limit: Int = 60) -> [SearchResult] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map { Array($0) }
        guard !terms.isEmpty else { return [] }
        var results: [SearchResult] = []
        results.reserveCapacity(256)
        for item in items {
            var total = 0
            var hits = Set<Int>()
            var via: String?
            var ok = true
            for term in terms {
                var best = Int.min
                var bestHits: [Int] = []
                var bestVia: String?
                // File name (highest weight), then the whole path.
                if let m = Fuzzy.match(term, in: item.fileName, lower: item.fileLower) {
                    best = m.score + 25
                    bestHits = m.indices.map { $0 + item.fileNameOffset }
                }
                if let m = Fuzzy.match(term, in: item.path, lower: item.pathLower), m.score > best {
                    best = m.score; bestHits = m.indices
                }
                if let m = Fuzzy.match(term, in: item.name, lower: item.nameLower), m.score + 15 > best {
                    best = m.score + 15; bestHits = []; bestVia = "title"
                }
                let t = String(term)
                if best == Int.min || best < 20 {
                    if item.urlLower.contains(t) { best = max(best, 18 + t.count); bestVia = bestVia ?? "url" }
                    else if t.count >= 3, item.textLower.contains(t) { best = max(best, 8 + t.count); bestVia = bestVia ?? "docs" }
                }
                guard best != Int.min else { ok = false; break }
                total += best
                hits.formUnion(bestHits)
                if bestHits.isEmpty, via == nil { via = bestVia }
            }
            if ok { results.append(SearchResult(item: item, score: total, pathHits: hits, via: via)) }
        }
        results.sort { $0.score != $1.score ? $0.score > $1.score : $0.item.path.count < $1.item.path.count }
        return Array(results.prefix(limit))
    }
}
