import FleetModel
import Foundation
import Testing

/// The search rules. The same queries against the web page's own `spSearch` are checked in
/// `scripts/app-check.sh search`.
struct SearchTests {
    typealias S = BoardSamples

    @Test func everyTermMustMatchAndATitleHitRanksFirst() {
        let board = S.board([
            S.card("a", title: "Renewal call notes", extra: #", "background": "The export is late""#),
            S.card("b", title: "Export the renewal list"),
            S.card("c", title: "Unrelated"),
        ])
        let groups = Search.run(Search.terms("renewal  EXPORT"), board: board)
        #expect(groups.map(\.group) == [.otherOpen])
        #expect(groups[0].results.map(\.title) == ["Export the renewal list", "Renewal call notes"])
        #expect(groups[0].results[0].snippet == nil)
        #expect(groups[0].results[1].snippet == "The export is late")
    }

    @Test func groupsFollowTheBoardsOrderAndLimits() {
        let closed = (0..<12).map { S.card("closed\($0)", status: "done", title: "Item \($0)", extra: #", "closed_at": "2026-12-0\#($0 % 7 + 1)T10:00:00Z""#) }
        let open = (0..<30).map { S.card("open\($0)", title: "Item open \($0)") }
        let groups = Search.run(Search.terms("item"), board: S.board(open + closed + [S.card("s", status: "snoozed", title: "Item snoozed")]))
        #expect(groups.map(\.group) == [.otherOpen, .snoozed, .closed])
        #expect(groups.map(\.results.count) == [25, 1, 10])
        // Ties on score and time keep the board's order.
        #expect(groups[0].results.prefix(3).map(\.title) == ["Item open 0", "Item open 1", "Item open 2"])
        // Closed: newest first.
        #expect(groups[2].results.first?.target == .card("closed6"))
    }

    @Test func aSnippetIsCutAroundTheFirstHit() {
        let body = String(repeating: "word ", count: 30) + "**needle** in `code` " + String(repeating: "tail ", count: 40)
        let board = S.board([S.card("a", title: "x", extra: #", "found": "\#(body)""#)])
        let snip = Search.run(["needle"], board: board).first?.results.first?.snippet ?? ""
        #expect(snip.hasPrefix("\u{2026}") && snip.hasSuffix("\u{2026}"))
        #expect(snip.contains("needle in code"))
        #expect(snip.dropFirst().dropLast().utf16.count == 160)
    }

    @Test func marksIgnoreCase() {
        let text = "Export the RENEWAL list"
        #expect(Search.marks(text, terms: ["renewal", "export"]).map { String(text[$0]) } == ["Export", "RENEWAL"])
    }

    @Test func fiveHundredCardsSearchInUnderFiftyMilliseconds() {
        let cards = (0..<500).map { i in
            S.card("card-\(i)", title: "Card \(i) about the rollout", extra: #", "background": "\#(String(repeating: "Some background text for the card. ", count: 20))", "found": "Found \#(i)""#)
        }
        let board = S.board(cards)
        // Each keystroke's best of 3 runs: one run alone fails whenever the machine is busy (other
        // builds took one to 63 ms), while a search that is really slow is slow every time.
        var slowest = Duration.zero
        for query in ["r", "ro", "rol", "roll", "rollout", "rollout b", "rollout ba", "rollout back"] {
            let best = (0..<3).map { _ in
                let start = ContinuousClock.now
                _ = Search.run(Search.terms(query), board: board)
                return ContinuousClock.now - start
            }.min()!
            slowest = max(slowest, best)
        }
        #expect(slowest < .milliseconds(50), "slowest keystroke took \(slowest)")
    }
}
