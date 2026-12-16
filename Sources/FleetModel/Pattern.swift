import Foundation

/// A compiled regular expression. Card text is parsed on every open, and Swift's Regex literals
/// were about 50 times slower than this on the board's rules.
struct Pattern: Sendable {
    private let regex: NSRegularExpression

    init(_ pattern: String) {
        regex = try! NSRegularExpression(pattern: pattern)
    }

    /// Matches the whole string: each capture group's text, or nil when the line does not match.
    func whole(_ text: String) -> [Substring?]? {
        let ns = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, options: [.anchored], range: ns),
              m.range.location == 0, m.range.length == ns.length else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { text[$0] } }
    }

    /// Every match, each as the ranges of the whole match and its groups (nil for a group that did not take part).
    func matches(_ text: String) -> [[Range<String.Index>?]] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { m in
            (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text) }
        }
    }
}
