import Foundation
import Testing
@testable import FleetModel

/// The view rules on the recorded fixture board, at a fixed time.
struct BoardListsTests {
    static let now = try! Date("2026-12-07T19:00:00Z", strategy: .iso8601)
    static let lists = BoardLists(board: try! JSONDecoder().decode(BoardSnapshot.self, from: Fixtures.data("api/cards.json")), now: now)

    @Test func eachViewHoldsTheBoardsCards() {
        let l = Self.lists
        #expect(l.questOpen.compactMap(\.card) == ["fx-slack-thread", "fx-choice-task", "fx-big-brief"])
        #expect(l.quick.map(\.id) == ["fx-slack-thread", "fx-github-inline", "fx-email-new", "fx-bench-send"])
        #expect(l.focus.map(\.id) == ["fx-text-copy", "fx-github-multi", "fx-email-reply", "fx-choice-task", "fx-big-brief"])
        #expect(l.everything.count == 11 && l.needsYou == "11 need you" && l.windowTitle == "(11) \(AgentName.midSentence)'s board")
        #expect(l.snoozed.map(\.id) == ["fx-snoozed"])
        #expect(l.closed.map(\.id) == ["fx-dismissed", "fx-sent"])
    }

    @Test func theSidebarCountsAndMetaLines() {
        let nav = Self.lists.nav
        #expect(nav.map(\.view) == BoardView.allCases)
        #expect(nav[0].count == 3 && !nav[0].done && nav[0].subtitle == "Needs you now, ranked by \(AgentName.midSentence)")
        #expect(nav[3].count == 11 && nav[4].count == 1 && nav[6].count == 2)
        #expect(nav[5].subtitle == "2 waiting · 1 late" && nav[5].tone == .late && nav[5].count == 2)
        #expect(nav[7].subtitle == "Anything, no card needed" && nav[7].count == nil)
        let unread = BoardLists(board: Self.lists.board, now: Self.now, chatUnread: 2).nav[7]
        #expect(unread.subtitle == "2 new from \(AgentName.midSentence)" && unread.tone == .new && unread.count == 2)
    }

    @Test func aTileWithNothingLeftIsDone() {
        let empty = BoardSamples.board([BoardSamples.card("a", status: "done")])
        let nav = BoardLists(board: empty, now: Self.now).nav
        #expect(nav[0].done && nav[0].subtitle == "Quest log complete. Nice work." && nav[1].subtitle == "All done for now")
        #expect(BoardLists(board: empty, now: Self.now).note(.everything) == "Nothing needs you right now. Zoe is napping on the keyboard.")
    }

    @Test func everythingGroupsByProjectWithOtherLast() {
        let sections = Self.lists.sections(.everything)
        #expect(sections.map(\.title) == ["Sample rollout", "Other"])
        #expect(sections.map(\.count) == [4, 7])
        guard case .card(let row) = sections[0].rows[0] else { Issue.record("not a card"); return }
        #expect(!row.chips.contains(Chip("Sample rollout")))
        guard case .card(let quick) = Self.lists.sections(.quick)[0].rows[0] else { return }
        #expect(quick.chips.map(\.text) == ["Slack", "Sample rollout", "Draft ready", "2 min"])
    }

    @Test func waitingGroupsByPerson() {
        let sections = Self.lists.sections(.waiting)
        #expect(sections.map(\.title) == ["Robin", "IT"])
        guard case .waiting(let robin) = sections[0].rows[0], case .waiting(let it) = sections[1].rows[0] else { return }
        #expect(robin.due == Chip("Overdue", .orange) && robin.since == "waiting 17d" && !robin.noContext)
        #expect(it.due == nil && it.noContext)
    }

    @Test func theQuestLogShowsClearedItems() {
        let rows = Self.lists.sections(.quest)[0].rows
        guard case .quest(let last) = rows[3] else { return }
        #expect(last.cleared && last.enabled)
        #expect(Self.lists.firstSelection(.quest) == .card("fx-slack-thread"))
        #expect(Self.lists.defaultView == .quest)
    }

    /// The dots hold from Send until the board's copy of the note, then the board decides.
    @Test func aNoteOnItsWayKeepsTheDotsUntilTheBoardHasIt() {
        #expect(ReplyState.shown(sending: true, onItsWay: true, board: nil) == .sending)
        #expect(ReplyState.shown(sending: false, onItsWay: true, board: nil) == .sending)
        #expect(ReplyState.shown(sending: false, onItsWay: false, board: .queued) == .queued)
        #expect(ReplyState.shown(sending: false, onItsWay: true, board: .chloeHasIt) == .chloeHasIt)
        #expect(ReplyState.shown(sending: false, onItsWay: false, board: nil) == nil)
    }

    @Test func rowsShowAgeUpdatedAndReplyState() {
        let card = #"{"id": "x", "title": "t", "source": "slack", "created": "2026-12-07T10:00:00Z", "updated": "2026-12-07T12:00:00Z", "status": "open"}"#
        let board = try! JSONDecoder().decode(BoardSnapshot.self, from: Data(#"{"cards": [\#(card)], "now": "", "replying": {"x": false}}"#.utf8))
        let row = CardRowInfo(board.cards[0], showProject: true, replying: board.replying)
        #expect(row.age?.text(now: Self.now) == "9h ago" && row.updated?.text(now: Self.now) == "upd 7h ago" && row.reply == .queued)
    }

    /// Like the web board, a card unchanged since it was created still shows when it was last updated.
    @Test func anUnchangedCardStillShowsItsUpdatedTime() throws {
        let card = #"{"id": "x", "title": "t", "source": "slack", "created": "2026-12-07T10:00:00Z", "updated": "2026-12-07T10:00:00Z", "status": "open"}"#
        let board = try JSONDecoder().decode(BoardSnapshot.self, from: Data(#"{"cards": [\#(card)], "now": ""}"#.utf8))
        let row = CardRowInfo(board.cards[0], showProject: true, replying: [:])
        #expect(row.updated?.text(now: Self.now) == "upd 9h ago")
        let detail = CardDetail(board.cards[0], cardIDs: [])
        #expect(detail.meta.created.text(now: Self.now) == "Created 9h ago" && detail.meta.updated?.text(now: Self.now) == "Updated 9h ago")
        #expect(detail.meta.updated?.full(zone: TimeZone(identifier: "America/Denver")!) == "Mon, Dec 7 at 3:00 AM MST")
    }
}
