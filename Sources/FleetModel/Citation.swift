import Foundation

/// One entry of a card's `sources`: what the card's text cites as [n], numbered from 1.
public typealias CardSourceLink = Record<CardSourceLinkFields>
public struct CardSourceLinkFields: RecordFields {
    public var url: String?
    public var title: String?
    public var summary: String?
    public enum CodingKeys: String, CodingKey, CaseIterable { case url, title, summary }
}

/// A source as card text cites it: the [n] pill and its hover preview.
public struct Citation: Hashable, Sendable {
    public var number: Int
    public var url: String
    /// The source's title, or its url when it has none, as the page shows it.
    public var title: String
    public var summary: String
    /// The url's host without "www.", shown above the title.
    public var site: String

    /// The card's sources by number. A source without an http or https url cites nothing, so
    /// its [n] stays plain text, as on the page.
    public static func numbered(_ sources: [CardSourceLink]?) -> [Int: Citation] {
        var out: [Int: Citation] = [:]
        for (i, s) in (sources ?? []).enumerated() {
            guard let url = s.url, let parsed = URL(string: url), ["http", "https"].contains(parsed.scheme?.lowercased()),
                  let host = parsed.host() else { continue }
            out[i + 1] = Citation(number: i + 1, url: url, title: s.title.flatMap { $0.isEmpty ? nil : $0 } ?? url,
                                  summary: s.summary ?? "", site: host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
        }
        return out
    }
}

/// Turns each [n] in plain text into a citation run when source n exists. Text that is
/// already a link or code is left alone.
struct Citer {
    let citations: [Int: Citation]

    func cite(_ runs: [InlineRun]) -> [InlineRun] {
        guard !citations.isEmpty else { return runs }
        return runs.flatMap { run -> [InlineRun] in
            guard run.link == nil, !run.code else { return [run] }
            var out: [InlineRun] = []
            var at = run.text.startIndex
            for m in P.cite.matches(run.text) {
                guard let whole = m[0], let n = m[1].flatMap({ Int(run.text[$0]) }), let c = citations[n] else { continue }
                if at < whole.lowerBound { out.append(piece(run, String(run.text[at..<whole.lowerBound]))) }
                var pill = piece(run, "[\(n)]")
                pill.link = .url(c.url)
                pill.citation = c
                out.append(pill)
                at = whole.upperBound
            }
            if out.isEmpty { return [run] }
            if at < run.text.endIndex { out.append(piece(run, String(run.text[at...]))) }
            return out
        }
    }

    private func piece(_ run: InlineRun, _ text: String) -> InlineRun {
        var r = run
        r.text = text
        return r
    }

    private enum P {
        static let cite = Pattern(#"\[(\d+)\]"#)
    }
}
