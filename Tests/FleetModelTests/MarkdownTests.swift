import Foundation
import Testing
@testable import FleetModel

struct MarkdownTests {
    /// The user's note: **mac-app-progress** in chat showed only as bold. A card id links inside
    /// bold, and an issue id links in plain text, in the agent's messages and in the user's.
    @Test func chatLinksCardIdsInBoldAndIssueIds() {
        let ids: Set<String> = ["mac-app-progress"]
        for fromChloe in [true, false] {
            let m = Message(fromChloe: fromChloe, at: "", text: "See **mac-app-progress** and ABC-1294.", files: [])
            #expect(m.blocks(cardIDs: ids) == [.paragraph([
                InlineRun("See "),
                InlineRun("mac-app-progress", bold: true, link: .card("mac-app-progress")),
                InlineRun(" and "),
                InlineRun("ABC-1294", link: .url("https://linear.app/your-workspace/issue/ABC-1294")),
                InlineRun("."),
            ])], "from \(AgentName.midSentence): \(fromChloe)")
        }
    }

    /// The user's note from the Phase 4 check: a pasted log ran together on one highlighted line.
    @Test func usersMessagesKeepLineBreaksAndCodeBlocks() {
        let pasted = "Build failed:\n`error: no member 'fg'\n  230 | Text(x)\n      |     ^`\nsee **this**\n```\nlet a = 1\n    b\n```\nthanks"
        #expect(Markdown.message(pasted) == [
            .paragraph([InlineRun("Build failed:")]),
            .code("error: no member 'fg'\n  230 | Text(x)\n      |     ^"),
            .paragraph([InlineRun("see "), InlineRun("this", bold: true)]),
            .code("let a = 1\n    b"),
            .paragraph([InlineRun("thanks")]),
        ])
        #expect(Markdown.message("one\ntwo `x` three") == [.paragraph([InlineRun("one\ntwo "), InlineRun("x", code: true), InlineRun(" three")])])
    }

    @Test func blocksFollowTheBoardsRules() {
        let blocks = Markdown.parse("## Head\nline one\nline two\n\n- a\n- b\n1. c\n> quoted\n> more\n```\nlet x = 1\n  y\n```")
        #expect(blocks == [
            .heading([InlineRun("Head")]),
            .paragraph([InlineRun("line one line two")]),
            .list(ordered: false, items: [[InlineRun("a")], [InlineRun("b")]]),
            .list(ordered: true, items: [[InlineRun("c")]]),
            .quote([InlineRun("quoted more")]),
            .code("let x = 1\n  y"),
        ])
    }

    @Test func tablesKeepAlignmentAndEscapedPipes() {
        guard case .table(let t) = Markdown.parse("| A | B | C |\n|:---|---:|:---:|\n| x \\| y | `a|b` | 3 |").first else {
            Issue.record("no table"); return
        }
        #expect(t.alignments == [.leading, .trailing, .center])
        #expect(t.rows[0][0] == [InlineRun("x | y")])
        #expect(t.rows[0][1] == [InlineRun("a|b", code: true)])
    }

    @Test func aTableWithoutItsRuleIsParagraphs() {
        #expect(Markdown.parse("| a |\n| b |") == [.paragraph([InlineRun("| a |")]), .paragraph([InlineRun("| b |")])])
    }

    @Test func inlineStyles() {
        let runs = Markdown.inline("Use **bold `x`**, _soft_ and [docs](https://ex.com/a) or https://ex.org now")
        #expect(runs == [
            InlineRun("Use "), InlineRun("bold ", bold: true), InlineRun("x", bold: true, code: true), InlineRun(", "),
            InlineRun("soft", italic: true), InlineRun(" and "), InlineRun("docs", link: .url("https://ex.com/a")),
            InlineRun(" or "), InlineRun("https://ex.org", link: .url("https://ex.org")), InlineRun(" now"),
        ])
    }

    @Test func snakeCaseIsNotItalic() {
        #expect(Markdown.inline("a snake_case_name here") == [InlineRun("a snake_case_name here")])
    }

    @Test func cardAndLinearIdsBecomeLinks() {
        let runs = Markdown.inline("See fx-big-brief and ABC-1270, not fx-big-brief-2 or `ENG-55`", cardIDs: ["fx-big-brief"])
        #expect(runs.contains(InlineRun("fx-big-brief", link: .card("fx-big-brief"))))
        #expect(runs.contains(InlineRun("ABC-1270", link: .url("https://linear.app/your-workspace/issue/ABC-1270"))))
        #expect(runs.contains(InlineRun("ENG-55", code: true, link: .url("https://linear.app/your-workspace/issue/ENG-55"))))
        #expect(runs.filter { $0.link == .card("fx-big-brief") }.count == 1)
    }

    /// The page's rule: an id links only where it is not after a slash, dot or hyphen and not
    /// before a slash or hyphen. Ids with other characters (a dot) still link.
    @Test func cardIdsLinkOnlyAsWholeWords() {
        let ids: Set<String> = ["fx-big", "fx-big-brief", "ev_fa891d.md", "prep-2026-12-08"]
        let text = "fx-big, (fx-big-brief) out/fx-big a.fx-big fx-big/x fx-big_2 ev_fa891d.md prep-2026-12-08."
        let linked = Markdown.inline(text, cardIDs: ids).compactMap { r -> String? in
            if case .card(let id) = r.link { return id } else { return nil }
        }
        #expect(linked == ["fx-big", "fx-big-brief", "ev_fa891d.md", "prep-2026-12-08"])
    }

    /// The board logs a card note on one line, from its own clock in the same minute.
    @Test func theBoardsCopyOfANoteMatchesWhatUserSent() {
        let sent = Message(fromChloe: false, at: "2026-12-08T19:58:42Z", text: "Two lines\n\nof note", files: [])
        let copy = Message(fromChloe: false, at: "2026-12-08T19:58:40Z", text: "Two lines of note", files: [])
        let older = Message(fromChloe: false, at: "2026-12-08T19:57:59Z", text: "Two lines of note", files: [])
        let chloe = Message(fromChloe: true, at: "2026-12-08T19:59:00Z", text: "Two lines of note", files: [])
        #expect(copy.isCopy(of: sent) && !older.isCopy(of: sent) && !chloe.isCopy(of: sent))
    }

    /// The user, Dec 9: each [n] with a source n is a citation pill linking to it, as on the page.
    /// No source n, a source without a web url, code and link text keep their [n] as text.
    @Test func numberedSourcesBecomeCitations() throws {
        let card = try JSONDecoder().decode(Card.self, from: Data(BoardSamples.card("cites", extra: #"""
            , "found": "Lobby rules [1][2] **bold [1]** `[1]` [1](https://x.io) [3] [9].",
              "thread": [{"at": "2026-12-09T17:00:00Z", "text": "See [2]."}],
              "sources": [{"url": "https://www.learn.microsoft.com/teams", "title": "Manage bots", "summary": "Bots wait."},
                          {"url": "https://docs.recall.ai/zoom"}, {"url": "file:///etc/hosts", "title": "Local"}]
            """#).utf8))
        let one = Citation(number: 1, url: "https://www.learn.microsoft.com/teams", title: "Manage bots", summary: "Bots wait.",
                           site: "learn.microsoft.com")
        let two = Citation(number: 2, url: "https://docs.recall.ai/zoom", title: "https://docs.recall.ai/zoom", summary: "",
                           site: "docs.recall.ai")
        let detail = CardDetail(card, cardIDs: [])
        guard case .sections(let sections) = detail.body else { Issue.record("no sections"); return }
        #expect(sections[1].blocks == [.paragraph([
            InlineRun("Lobby rules "),
            InlineRun("[1]", link: .url(one.url), citation: one),
            InlineRun("[2]", link: .url(two.url), citation: two),
            InlineRun(" "),
            InlineRun("bold ", bold: true),
            InlineRun("[1]", bold: true, link: .url(one.url), citation: one),
            InlineRun(" "),
            InlineRun("[1]", code: true),
            InlineRun(" "),
            InlineRun("1", link: .url("https://x.io")),
            InlineRun(" [3] [9]."),
        ])])
        let reply = try #require(detail.conversation.first)
        #expect(reply.blocks(cardIDs: []) == [.paragraph([InlineRun("See "), InlineRun("[2]", link: .url(two.url), citation: two), InlineRun(".")])])
    }
}
