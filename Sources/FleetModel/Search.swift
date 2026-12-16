import Foundation

/// Cmd+K search over cards and waiting items, by the web board's rules (`spSearch` in
/// board/index.html): every term must match, a title that holds every term ranks first, ties go
/// to the newest, at most 25 a group and 10 for Closed.
public enum Search {
    public enum Group: String, CaseIterable, Sendable {
        case quest = "Quest log", quick = "Quick", focus = "Focus", otherOpen = "Other open"
        case waiting = "Waiting on people", snoozed = "Snoozed", closed = "Closed"

        var limit: Int { self == .closed ? 10 : 25 }
    }

    public struct Result: Hashable, Sendable {
        public var group: Group
        public var title: String
        /// Text around the first hit in the body, when the title does not hold every term.
        public var snippet: String?
        /// Project and source, shown when there is no snippet.
        public var meta: String
        public var target: Selection
        var score: Int
        var when: String
    }

    /// Lower-cased words of the query.
    public static func terms(_ query: String) -> [String] {
        query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public static func run(_ terms: [String], board: BoardSnapshot) -> [(group: Group, results: [Result])] {
        let questIDs = Set((board.attack?.items ?? []).compactMap(\.card))
        var out: [Result] = []
        for c in board.cards {
            let body = [c.background, c.found, c.recommendation, c.draft?.body, c.legacyMarkdown]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            let source = CardChips.sourceNames[c.source.rawValue] ?? c.source.rawValue
            let hay = [c.title, c.id, source, c.project?.name, body].compactMap { $0 }.filter { !$0.isEmpty }
                .joined(separator: " ").lowercased()
            guard terms.allSatisfy(hay.contains) else { continue }
            let title = c.title.lowercased()
            let inTitle = terms.filter(title.contains).count
            let titleHit = !terms.isEmpty && inTitle == terms.count
            out.append(Result(group: group(c, questIDs), title: c.title,
                              snippet: titleHit ? nil : snippet(body, terms),
                              meta: [c.project?.name, source].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                              target: .card(c.id), score: (titleHit ? 5 : 0) + inTitle, when: c.closedAt ?? c.created))
        }
        for w in board.attack?.waiting ?? [] {
            let hay = [w.person, w.what, w.context].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ").lowercased()
            guard terms.allSatisfy(hay.contains) else { continue }
            out.append(Result(group: .waiting, title: "\(w.person): \(w.what)", snippet: snippet(w.context ?? "", terms),
                              meta: "", target: .waiting(WaitingKey(w)), score: 1, when: w.since ?? ""))
        }
        return Group.allCases.compactMap { g in
            // Stable, as the page's sort is: equal score and time keep the board's order.
            let list = out.enumerated().filter { $0.element.group == g }.sorted { a, b in
                if a.element.score != b.element.score { return a.element.score > b.element.score }
                if a.element.when != b.element.when { return a.element.when > b.element.when }
                return a.offset < b.offset
            }.prefix(g.limit).map(\.element)
            return list.isEmpty ? nil : (g, Array(list))
        }
    }

    static func group(_ c: Card, _ questIDs: Set<String>) -> Group {
        if BoardEvents.isOpen(c) {
            if questIDs.contains(c.id) { return .quest }
            return c.effort == .known(.quick) ? .quick : c.effort == .known(.focus) ? .focus : .otherOpen
        }
        return c.status == .known(.snoozed) ? .snoozed : .closed
    }

    static let markup = try! NSRegularExpression(pattern: "[*`#>_]")
    static let spaces = try! NSRegularExpression(pattern: "\\s+")

    /// From 50 characters before the first hit to 110 after it, Markdown marks dropped, with
    /// ellipses where it was cut. Counted in UTF-16 units, as the page counts.
    static func snippet(_ raw: String, _ terms: [String]) -> String? {
        var s = raw as NSString
        s = markup.stringByReplacingMatches(in: s as String, range: NSRange(location: 0, length: s.length), withTemplate: "") as NSString
        s = spaces.stringByReplacingMatches(in: s as String, range: NSRange(location: 0, length: s.length), withTemplate: " ") as NSString
        s = s.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
        let low = s.lowercased as NSString
        let at = terms.map { low.range(of: $0).location }.filter { $0 != NSNotFound }.min()
        guard let at else { return nil }
        let start = max(0, at - 50)
        let end = min(s.length, at + 110)
        return (start > 0 ? "\u{2026}" : "") + s.substring(with: NSRange(location: start, length: end - start)) + (at + 110 < s.length ? "\u{2026}" : "")
    }

    /// Where each term occurs in a shown text, case ignored, for the highlight. Earlier and longer
    /// matches win, as the page's one regular expression of all terms does.
    public static func marks(_ text: String, terms: [String]) -> [Range<String.Index>] {
        guard !terms.isEmpty else { return [] }
        let pattern = terms.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        guard let re = try? NSRegularExpression(pattern: "(" + pattern + ")", options: .caseInsensitive) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }

    /// The view an opened result shows in: its group's view, Closed for a card closed in the last
    /// 7 days, else Everything.
    public static func view(for result: Result, lists: BoardLists) -> BoardView {
        switch result.group {
        case .quest: return .quest
        case .quick: return .quick
        case .focus: return .focus
        case .otherOpen: return .everything
        case .snoozed: return .snoozed
        case .waiting: return .waiting
        case .closed:
            let closed = lists.card(result.target.cardID).flatMap { TimeText.date($0.closedAt) }
            return closed.map { lists.now.timeIntervalSince($0) < BoardLists.closedWindow } == true ? .closed : .everything
        }
    }
}
