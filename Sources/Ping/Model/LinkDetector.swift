import Foundation

enum LinkDetector {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func url(from value: String) -> URL? {
        let s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count < 4096, !s.contains(" "), let url = URL(string: s), isWeb(url) else { return nil }
        return url
    }

    static func link(at index: Int, in text: NSString) -> URL? {
        guard index >= 0, index < text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: index, length: 0))
        guard line.length < 100_000 else { return nil }
        let match = detector?.matches(in: text as String, range: line).first {
            NSLocationInRange(index, $0.range) || index == NSMaxRange($0.range) - 1
        }
        guard let url = match?.url, isWeb(url) else { return nil }
        return url
    }

    private static func isWeb(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return url.host?.isEmpty == false
    }
}
