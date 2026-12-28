import Foundation

/// Card text parsed by the web board's own Markdown rules, so both show the same structure:
/// paragraphs (lines joined by a space), one heading size, flat bullet and numbered lists,
/// tables with alignment and escaped pipes, fenced code, quotes, and the inline styles.
public enum MarkdownBlock: Hashable, Sendable {
    case paragraph([InlineRun])
    case heading([InlineRun])
    case list(ordered: Bool, items: [[InlineRun]])
    case table(MarkdownTable)
    case code(String)
    case quote([InlineRun])
}

public struct MarkdownTable: Hashable, Sendable {
    public enum Alignment: Sendable, Hashable { case leading, center, trailing }
    public var header: [[InlineRun]]
    public var alignments: [Alignment]
    public var rows: [[[InlineRun]]]

    public func alignment(_ column: Int) -> Alignment {
        alignments.indices.contains(column) ? alignments[column] : .leading
    }
}

/// Where a link in card text goes: a web page, or another card on the board.
public enum LinkTarget: Hashable, Sendable {
    case url(String)
    case card(String)
}

/// A stretch of text with one style.
public struct InlineRun: Hashable, Sendable {
    public var text: String
    public var bold = false
    public var italic = false
    public var code = false
    public var link: LinkTarget?
    /// A [n] that cites one of the card's sources: drawn as a pill that links to it.
    public var citation: Citation?

    public init(_ text: String, bold: Bool = false, italic: Bool = false, code: Bool = false, link: LinkTarget? = nil,
                citation: Citation? = nil) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.code = code
        self.link = link
        self.citation = citation
    }

    func sameStyle(_ other: InlineRun) -> Bool {
        bold == other.bold && italic == other.italic && code == other.code && link == other.link && citation == other.citation
    }
}

public enum Markdown {
    /// Parses card text. `cardIDs` are the cards on the board: their ids in the text become card
    /// links, as Linear ids (the team keys in `LinearLinks`) become Linear links. Each [n] with a source n in
    /// `citations` becomes a citation.
    public static func parse(_ source: String?, cardIDs: Set<String> = [], citations: [Int: Citation] = [:]) -> [MarkdownBlock] {
        let links = Linker(cardIDs: cardIDs)
        let citer = Citer(citations: citations)
        let inline = { (s: String) in links.link(citer.cite(Inline.parse(s))) }
        var out: [MarkdownBlock] = []
        var list: (ordered: Bool, items: [[InlineRun]])?
        var para: [String] = []
        var table: [String] = []
        var fence: [String]?
        var quote: [String] = []

        func flush() { if !para.isEmpty { out.append(.paragraph(inline(para.joined(separator: " ")))); para = [] } }
        func close() { if let l = list { out.append(.list(ordered: l.ordered, items: l.items)); list = nil } }
        func endTable() { if !table.isEmpty { out += tableBlocks(table, inline); table = [] } }
        func endQuote() { if !quote.isEmpty { out.append(.quote(inline(quote.joined(separator: " ")))); quote = [] } }
        func item(_ text: String, ordered: Bool) {
            flush()
            if list?.ordered != ordered { close(); list = (ordered, []) }
            list!.items.append(inline(text))
        }

        for raw in (source ?? "").components(separatedBy: "\n") {
            let line = raw.trimmingTrailingWhitespace
            if fence != nil {
                if P.fence.whole(line) != nil { out.append(.code(fence!.joined(separator: "\n"))); fence = nil }
                else { fence!.append(raw) }
                continue
            }
            if P.fence.whole(line) != nil { flush(); close(); endTable(); endQuote(); fence = []; continue }
            if P.tableRow.whole(line) != nil { flush(); close(); endQuote(); table.append(line); continue }
            endTable()
            if let m = P.quote.whole(line) { flush(); close(); quote.append(String(m[1] ?? "")); continue }
            endQuote()
            if line.trimmingCharacters(in: .whitespaces).isEmpty { flush(); close(); continue }
            if let m = P.heading.whole(line) { flush(); close(); out.append(.heading(inline(String(m[1] ?? "")))); continue }
            if let m = P.bullet.whole(line) { item(String(m[1] ?? ""), ordered: false); continue }
            if let m = P.numbered.whole(line) { item(String(m[1] ?? ""), ordered: true); continue }
            close()
            para.append(line.trimmingCharacters(in: .whitespaces))
        }
        if let fence { out.append(.code(fence.joined(separator: "\n"))) }
        flush(); close(); endTable(); endQuote()
        return out
    }

    /// The user's own chat text, shown as they typed it, as the page does: every line break stays.
    /// Fenced code, and a code span that runs over several lines (a pasted log), become code
    /// blocks. The rest keeps its inline styles.
    public static func message(_ text: String, cardIDs: Set<String> = []) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = []
        var prose: [String] = []
        var fence: [String]?
        func flush() {
            let joined = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
            prose = []
            guard !joined.isEmpty else { return }
            var runs: [InlineRun] = []
            func paragraph() {
                // The line breaks around a code block belong to the block.
                if let i = runs.indices.first { runs[i].text = String(runs[i].text.drop { $0 == "\n" }) }
                if let i = runs.indices.last { runs[i].text = String(runs[i].text.reversed().drop { $0 == "\n" }.reversed()) }
                runs.removeAll { $0.text.isEmpty }
                if !runs.isEmpty { out.append(.paragraph(runs)) }
                runs = []
            }
            for run in inline(joined, cardIDs: cardIDs) {
                if run.code && run.text.contains("\n") {
                    paragraph()
                    out.append(.code(run.text.trimmingCharacters(in: .newlines)))
                } else {
                    runs.append(run)
                }
            }
            paragraph()
        }
        for line in text.components(separatedBy: "\n") {
            let isFence = P.fence.whole(line.trimmingTrailingWhitespace) != nil
            if fence != nil {
                if isFence { out.append(.code(fence!.joined(separator: "\n"))); fence = nil } else { fence!.append(line) }
            } else if isFence {
                flush()
                fence = []
            } else {
                prose.append(line)
            }
        }
        if let fence { out.append(.code(fence.joined(separator: "\n"))) }
        flush()
        return out
    }

    /// Inline text alone, for log lines and titles that are not block Markdown.
    /// The Linear page of an issue id from one of `LinearLinks.teamKeys`, or nil for any other text.
    public static func linearIssueURL(_ id: String) -> String? {
        P.linear.whole(id) == nil ? nil : issueURL(id)
    }

    static func issueURL(_ id: String) -> String { "https://linear.app/\(LinearLinks.workspace)/issue/\(id)" }

    public static func inline(_ text: String, cardIDs: Set<String> = []) -> [InlineRun] {
        Linker(cardIDs: cardIDs).link(Inline.parse(text))
    }

    private static func tableBlocks(_ rows: [String], _ inline: (String) -> [InlineRun]) -> [MarkdownBlock] {
        let isSep = { (r: String) in
            P.separator.whole(r.trimmingCharacters(in: .whitespaces)) != nil
        }
        guard rows.count >= 2, isSep(rows[1]) else { return rows.map { .paragraph(inline($0)) } }
        let alignments = cells(rows[1]).map { c -> MarkdownTable.Alignment in
            if P.center.whole(c) != nil { return .center }
            return c.hasSuffix("-:") ? .trailing : .leading
        }
        return [.table(MarkdownTable(header: cells(rows[0]).map(inline), alignments: alignments,
                                     rows: rows.dropFirst(2).map { cells($0).map(inline) }))]
    }

    /// Splits a table row on pipes that are not escaped and not inside `code`.
    static func cells(_ line: String) -> [String] {
        var s = Substring(line.trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("|") { s = s.dropFirst() }
        if s.hasSuffix("|") { s = s.dropLast() }
        var cells: [String] = []
        var cur = ""
        var code = false
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            let next = s.index(after: i)
            if ch == "\\", next < s.endIndex, s[next] == "|" { cur.append("|"); i = s.index(after: next); continue }
            if ch == "`" { code.toggle() }
            if ch == "|" && !code { cells.append(cur.trimmingCharacters(in: .whitespaces)); cur = ""; i = next; continue }
            cur.append(ch)
            i = next
        }
        cells.append(cur.trimmingCharacters(in: .whitespaces))
        return cells
    }
}

/// The board's inline rules, applied in its order: code, bold, italic, links, bare URLs. Like
/// the page's global replaces, each rule finds all its matches first, then edits them.
enum Inline {
    /// One character of text with its style. Each code span stands in as one placeholder until
    /// the end, so the other rules never look inside it.
    private struct Styled {
        var ch: Character
        var bold = false, italic = false
        var link: String?
        var code: Int?
    }

    private static let placeholder: Character = "\u{E000}"

    static func parse(_ text: String) -> [InlineRun] {
        var codes: [String] = []
        var chars: [Styled] = []
        var at = text.startIndex
        for m in P.code.matches(text) {
            guard let whole = m[0], let inner = m[1] else { continue }
            chars += text[at..<whole.lowerBound].map { Styled(ch: $0) }
            chars.append(Styled(ch: placeholder, code: codes.count))
            codes.append(String(text[inner]))
            at = whole.upperBound
        }
        chars += text[at...].map { Styled(ch: $0) }

        // Each rule: the group to keep, the span it replaces, and the style it adds.
        restyle(&chars, P.bold) { m, _ in (m[1], m[0]) } style: { s, _ in s.bold = true }
        restyle(&chars, P.italic) { m, _ in (m[2], m[1].map { $0.upperBound..<m[0]!.upperBound }) } style: { s, _ in s.italic = true }
        restyle(&chars, P.link) { m, _ in (m[1], m[0]) } style: { s, url in s.link = url }
        restyle(&chars, P.bare) { m, _ in (m[2], m[2]) } style: { s, url in if s.link == nil { s.link = url } }

        var runs: [InlineRun] = []
        for c in chars {
            let run = InlineRun(c.code.map { codes[$0] } ?? String(c.ch), bold: c.bold, italic: c.italic,
                                code: c.code != nil, link: c.link.map(LinkTarget.url))
            if let last = runs.last, last.sameStyle(run) { runs[runs.count - 1].text += run.text } else { runs.append(run) }
        }
        return runs
    }

    /// For each match, last first: styles the kept group and drops the rest of the span (the
    /// delimiters). The style gets the match's last group, the URL for link rules.
    private static func restyle(
        _ chars: inout [Styled], _ pattern: Pattern,
        parts: ([Range<String.Index>?], String) -> (keep: Range<String.Index>?, span: Range<String.Index>?),
        style: (inout Styled, String) -> Void
    ) {
        let text = String(chars.map(\.ch))
        let offset = { (i: String.Index) in text.distance(from: text.startIndex, to: i) }
        for m in pattern.matches(text).reversed() {
            let (keep, span) = parts(m, text)
            guard let keep, let span else { continue }
            let url = m.last.flatMap { $0 }.map { String(text[$0]) } ?? ""
            var kept = Array(chars[offset(keep.lowerBound)..<offset(keep.upperBound)])
            for i in kept.indices { style(&kept[i], url) }
            chars.replaceSubrange(offset(span.lowerBound)..<offset(span.upperBound), with: kept)
        }
    }
}

/// The board's Markdown rules, compiled once.
private enum P {
    static let fence = Pattern(#"\s*```.*"#)
    static let tableRow = Pattern(#"\s*\|.*\|\s*"#)
    static let quote = Pattern(#"\s*>\s?(.*)"#)
    static let heading = Pattern(#"#{1,6}\s+(.*)"#)
    static let bullet = Pattern(#"\s*[-*]\s+(.*)"#)
    static let numbered = Pattern(#"\s*\d+[.)]\s+(.*)"#)
    static let separator = Pattern(#"\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?"#)
    static let center = Pattern(#":-+:"#)
    static let code = Pattern(#"`([^`]+)`"#)
    static let bold = Pattern(#"\*\*([^*]+)\*\*"#)
    static let italic = Pattern(#"(^|[\s(])_([^_]+)_(?=[\s).,]|$)"#)
    static let link = Pattern(#"\[([^\]]+)\]\((https?://[^)\s]+)\)"#)
    static let bare = Pattern(#"(^|[\s(])(https?://[^\s<)]+)"#)
    static let linear = Pattern(#"\b(?:"# + LinearLinks.teamKeys.joined(separator: "|") + #")-\d{2,6}\b"#)
}

/// Turns card ids and Linear ids in plain text into links. Text that is already a link is left alone.
struct Linker {
    /// Ids of word characters and hyphens. One can only match a whole run of those characters,
    /// so the text is split into runs once and each run looked up, whatever the board's size.
    let plainIDs: Set<String>
    /// Any other id, longest first, found by searching the text for each.
    let otherIDs: [String]

    init(cardIDs: Set<String>) {
        let ids = cardIDs.filter { $0.count > 3 }
        plainIDs = ids.filter { $0.allSatisfy(Self.inRun) }
        otherIDs = ids.subtracting(plainIDs).sorted { $0.count > $1.count }
    }

    private static func inRun(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "-" }

    func link(_ runs: [InlineRun]) -> [InlineRun] {
        runs.flatMap { run -> [InlineRun] in
            guard run.link == nil else { return [run] }
            let hits = self.hits(in: run.text)
            guard !hits.isEmpty else { return [run] }
            var out: [InlineRun] = []
            var at = run.text.startIndex
            for (range, target) in hits where range.lowerBound >= at {
                if at < range.lowerBound { out.append(restyled(run, String(run.text[at..<range.lowerBound]))) }
                out.append(restyled(run, String(run.text[range]), link: target))
                at = range.upperBound
            }
            if at < run.text.endIndex { out.append(restyled(run, String(run.text[at...]))) }
            return out
        }
    }

    private func restyled(_ run: InlineRun, _ text: String, link: LinkTarget? = nil) -> InlineRun {
        var r = run
        r.text = text
        r.link = link
        return r
    }

    private func hits(in text: String) -> [(Range<String.Index>, LinkTarget)] {
        var hits: [(Range<String.Index>, LinkTarget)] = []
        for m in P.linear.matches(text) {
            guard let r = m[0] else { continue }
            hits.append((r, .url(Markdown.issueURL(String(text[r])))))
        }
        if !plainIDs.isEmpty {
            var i = text.startIndex
            while i < text.endIndex {
                guard Self.inRun(text[i]) else { i = text.index(after: i); continue }
                var end = text.index(after: i)
                while end < text.endIndex, Self.inRun(text[end]) { end = text.index(after: end) }
                let id = String(text[i..<end])
                if plainIDs.contains(id), boundary(before: i, in: text, extra: "/.-"), boundary(after: end, in: text, extra: "/-") {
                    hits.append((i..<end, .card(id)))
                }
                i = end
            }
        }
        for id in otherIDs {
            var from = text.startIndex
            while let r = text.range(of: id, range: from..<text.endIndex) {
                if boundary(before: r.lowerBound, in: text, extra: "/.-") && boundary(after: r.upperBound, in: text, extra: "/-") {
                    hits.append((r, .card(id)))
                }
                from = text.index(after: r.lowerBound)
            }
        }
        return hits.sorted { $0.0.lowerBound < $1.0.lowerBound }
    }

    private func boundary(before i: String.Index, in text: String, extra: String) -> Bool {
        guard i > text.startIndex else { return true }
        return !isWord(text[text.index(before: i)], extra)
    }

    private func boundary(after i: String.Index, in text: String, extra: String) -> Bool {
        guard i < text.endIndex else { return true }
        return !isWord(text[i], extra)
    }

    private func isWord(_ c: Character, _ extra: String) -> Bool {
        c.isLetter || c.isNumber || c == "_" || extra.contains(c)
    }
}

extension String {
    var trimmingTrailingWhitespace: String {
        var s = Substring(self)
        while let last = s.last, last.isWhitespace { s = s.dropLast() }
        return String(s)
    }
}
