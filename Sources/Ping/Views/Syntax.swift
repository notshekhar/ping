import AppKit

enum SyntaxLanguage {
    case plain, json, xml, yaml, javascript

    init(_ format: BodyFormat) {
        switch format {
        case .json: self = .json
        case .xml, .html: self = .xml
        case .yaml: self = .yaml
        default: self = .plain
        }
    }
}

/// Computes colour runs for a text in one pass. Thread-safe, so large bodies are highlighted off the main thread.
enum SyntaxHighlighter {
    typealias Run = (range: NSRange, color: NSColor)

    static func runs(for text: String, language: SyntaxLanguage) -> [Run] {
        switch language {
        case .json: return json(text)
        case .xml: return regexRuns(text, xmlRules)
        case .yaml: return regexRuns(text, yamlRules)
        case .javascript: return regexRuns(text, jsRules)
        case .plain: return []
        }
    }

    // MARK: JSON: hand-written scanner over UTF-16 (fast on multi-MB bodies)

    private static func json(_ text: String) -> [Run] {
        let u = Array(text.utf16)
        let n = u.count
        var runs: [Run] = []
        runs.reserveCapacity(n / 8)
        var i = 0
        let quote: UInt16 = 0x22, backslash: UInt16 = 0x5C, colon: UInt16 = 0x3A
        while i < n {
            let c = u[i]
            if c == quote {
                let start = i
                i += 1
                while i < n, u[i] != quote, u[i] != 0x0A {
                    if u[i] == backslash { i += 1 }
                    i += 1
                }
                i = min(i + 1, n)
                var j = i
                while j < n, u[j] == 0x20 || u[j] == 0x09 { j += 1 }
                let isKey = j < n && u[j] == colon
                runs.append((NSRange(location: start, length: i - start), isKey ? Palette.jsonKey : Palette.jsonString))
            } else if (c >= 0x30 && c <= 0x39) || c == 0x2D {
                let start = i
                i += 1
                while i < n, (u[i] >= 0x30 && u[i] <= 0x39) || u[i] == 0x2E || u[i] == 0x65 || u[i] == 0x45 || u[i] == 0x2B || u[i] == 0x2D { i += 1 }
                runs.append((NSRange(location: start, length: i - start), Palette.jsonNumber))
            } else if c == 0x74 || c == 0x66 || c == 0x6E { // t f n
                let start = i
                while i < n, u[i] >= 0x61 && u[i] <= 0x7A { i += 1 }
                let len = i - start
                if len == 4 || len == 5 { runs.append((NSRange(location: start, length: len), Palette.jsonLiteral)) }
            } else {
                i += 1
            }
        }
        return runs
    }

    // MARK: Regex-based (XML / HTML, YAML)

    private struct Rule { let regex: NSRegularExpression; let group: Int; let color: NSColor }

    private static func rule(_ p: String, _ group: Int = 0, _ color: NSColor, _ opts: NSRegularExpression.Options = []) -> Rule {
        Rule(regex: try! NSRegularExpression(pattern: p, options: opts), group: group, color: color)
    }

    private static let xmlRules: [Rule] = [
        rule(#"</?([A-Za-z_][\w:.-]*)"#, 1, Palette.jsonKey),
        rule(#"\s([A-Za-z_][\w:.-]*)(?==)"#, 1, Palette.jsonLiteral),
        rule(#""[^"]*"|'[^']*'"#, 0, Palette.jsonString),
        rule(#"<!--[\s\S]*?-->"#, 0, Palette.comment),
        rule(#"<\?[\s\S]*?\?>|<!DOCTYPE[^>]*>"#, 0, Palette.comment, [.caseInsensitive]),
    ]

    private static let yamlRules: [Rule] = [
        rule(#"^\s*(?:-\s+)?([^\s#:][^:#\n]*?)(?=:(?:\s|$))"#, 1, Palette.jsonKey, [.anchorsMatchLines]),
        rule(#""(?:[^"\\]|\\.)*"|'[^'\n]*'"#, 0, Palette.jsonString),
        rule(#"(?<=:\s)-?\d+(?:\.\d+)?\s*$"#, 0, Palette.jsonNumber, [.anchorsMatchLines]),
        rule(#"(?<=:\s)(?:true|false|null|~)\s*$"#, 0, Palette.jsonLiteral, [.anchorsMatchLines]),
        rule(#"#.*$"#, 0, Palette.comment, [.anchorsMatchLines]),
    ]

    private static let jsRules: [Rule] = [
        rule(#"\b(const|let|var|function|return|if|else|for|while|of|in|new|await|async|try|catch|throw|typeof|instanceof|true|false|null|undefined|this|break|continue|switch|case|default)\b"#, 0, Palette.jsonLiteral),
        rule(#"\b(ping|request|response|bru|req|res|test|expect|console|JSON)\b"#, 0, Palette.function),
        rule(#"\b\d+(\.\d+)?\b"#, 0, Palette.jsonNumber),
        rule(#""(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`"#, 0, Palette.jsonString),
        rule(#"//[^\n]*|/\*[\s\S]*?\*/"#, 0, Palette.comment),
    ]

    private static func regexRuns(_ text: String, _ rules: [Rule]) -> [Run] {
        let full = NSRange(location: 0, length: (text as NSString).length)
        var runs: [Run] = []
        for r in rules {
            for m in r.regex.matches(in: text, range: full) {
                let range = m.range(at: r.group)
                if range.location != NSNotFound { runs.append((range, r.color)) }
            }
        }
        return runs
    }
}
