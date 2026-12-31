import Foundation
import Testing
@testable import FleetModel

struct UnseenTests {
    @Test func countsUpAndClearsWhenOpened() {
        var unseen = Unseen()
        unseen.add([.newCard(card: "a"), .cardReply(card: "a", at: "t"), .newCard(card: "b"), .chloeChat(message: "m1"),
                    .chloeChat(message: "m2"), .sendFailed(card: "b", item: nil, attempt: ""), .watcherStale(lastRun: nil)])
        #expect(unseen.count == 5)
        unseen.open(.card("a"))
        #expect(unseen.count == 3)
        unseen.open(.chat)
        #expect(unseen.count == 1)
        unseen.open(.card("b"))
        #expect(unseen.count == 0)
    }

    @Test func aCardClosedElsewhereLeavesTheCount() {
        var unseen = Unseen()
        unseen.add([.newCard(card: "a"), .newCard(card: "b")])
        unseen.keep(onlyCurrent: [.newCard(card: "b")])
        #expect(unseen.count == 1)
    }

    @Test func badgeText() {
        #expect(Unseen.badge(0) == nil)
        #expect(Unseen.badge(7) == "7")
        #expect(Unseen.badge(120) == "99+")
    }
}

struct QuestLogTests {
    @Test func topFiveOpenItemsInOrder() throws {
        let ids = ["q1", "q2", "closed", "q3", "missing", "q4", "q5", "q6"]
        let cards = ids.filter { $0 != "missing" }.map { BoardSamples.card($0, status: $0 == "closed" ? "done" : "open") }
        let items = ids.map { #"{"card": "\#($0)", "title": "Do \#($0)"}"# }.joined(separator: ",")
        var json = String(decoding: try JSONEncoder().encode(BoardSamples.board(cards)), as: UTF8.self)
        json = String(json.dropLast()) + #", "attack": {"items": [\#(items)]}}"#
        let board = try JSONDecoder().decode(BoardSnapshot.self, from: Data(json.utf8))
        #expect(QuestLog.top(board).map(\.card) == ["q1", "q2", "q3", "q4", "q5"])
        #expect(QuestLog.top(board).first?.title == "Do q1")
    }
}

struct UnseenMenuTests {
    @Test func newestFirstNamedFromTheBoard() {
        var unseen = Unseen()
        unseen.add([.newCard(card: "a")])
        unseen.add([.chloeChat(message: "m1"), .cardReply(card: "b", at: "t")])
        let board = BoardSamples.board([BoardSamples.card("a"), BoardSamples.card("b")])
        let json = #"{"id": "m1", "at": "2026-12-07T10:00:00Z", "from": "chloe", "text": "Here is the summary.\nMore lines."}"#
        let chat = [try! JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))]
        let entries = unseen.needsYou(board: board, chat: chat, now: BoardSamples.noon)
        #expect(entries.map(\.kind) == ["\(AgentName.current) replied on the card", "\(AgentName.current) in chat", "New card"])
        #expect(entries.map(\.target) == [.card("b"), .chat, .card("a")] as [BoardTarget?])
        #expect(entries[1].title == "Here is the summary.")
        unseen.open(.chat)
        #expect(unseen.needsYou(board: board, chat: chat, now: BoardSamples.noon).map(\.target) == [.card("b"), .card("a")] as [BoardTarget?])
    }

    @Test func cardsThatWaitOnUserStayListedAfterTheUnseen() {
        var unseen = Unseen()
        unseen.add([.newCard(card: "new")])
        let board = BoardSamples.board([
            BoardSamples.card("new", extra: #", "choices": ["Yes", "No"]"#),
            BoardSamples.card("choose", extra: #", "choices": ["Yes", "No"], "updated": "2026-12-07T11:00:00Z""#),
            BoardSamples.card("chosen", extra: #", "choices": ["Yes", "No"], "choice": "Yes""#),
            #"{"id": "source", "title": "source", "source": "watcher", "created": "2026-12-07T09:00:00Z", "status": "open"}"#,
            BoardSamples.card("failed", status: "failed"),
            BoardSamples.card("quiet"),
            BoardSamples.card("snoozed", status: "snoozed", extra: #", "choices": ["Yes"]"#),
        ], watcher: nil)
        let entries = unseen.needsYou(board: board, chat: [], now: BoardSamples.noon)
        #expect(entries.map(\.kind) == ["New card", "Waiting on your choice", "Send failed", "Watcher or check failing", "It has not reported a run"])
        #expect(entries.map(\.target) == [.card("new"), .card("choose"), .card("failed"), .card("source"), nil] as [BoardTarget?])
    }

    @Test func aCountSavedBeforeTheMenuStillLoads() throws {
        var saved = Unseen()
        saved.add([.newCard(card: "a")])
        // The saved form before the menu listed items: the items alone.
        let full = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as! [String: Any]
        let old = try JSONSerialization.data(withJSONObject: ["items": full["items"]!])
        let unseen = try JSONDecoder().decode(Unseen.self, from: old)
        #expect(unseen.count == 1)
    }

    /// Marking read: an unseen item goes, and a new reply on the card brings the card back.
    @Test func markingAnUnseenItemReadClearsIt() {
        var unseen = Unseen()
        unseen.add([.cardReply(card: "a", at: "t1"), .newCard(card: "b")])
        let board = BoardSamples.board([BoardSamples.card("a"), BoardSamples.card("b")])
        let reply = unseen.needsYou(board: board, chat: [], now: BoardSamples.noon).first { $0.key == "reply|a|t1" }!
        unseen.markRead(reply, board: board)
        #expect(unseen.needsYou(board: board, chat: [], now: BoardSamples.noon).map(\.target) == [.card("b")] as [BoardTarget?])
        unseen.add([.cardReply(card: "a", at: "t2")])
        #expect(unseen.needsYou(board: board, chat: [], now: BoardSamples.noon).map(\.target) == [.card("a"), .card("b")] as [BoardTarget?])
    }

    /// A card waiting on the user stays off the list once read, until its card changes.
    @Test func aReadWaitingCardComesBackWhenItChanges() {
        var unseen = Unseen()
        let before = BoardSamples.board([BoardSamples.card("c", extra: #", "choices": ["Yes"], "updated": "2026-12-07T11:00:00Z""#)])
        let after = BoardSamples.board([BoardSamples.card("c", extra: #", "choices": ["Yes", "No"], "updated": "2026-12-07T11:30:00Z""#)])
        unseen.markRead(unseen.needsYou(board: before, chat: [], now: BoardSamples.noon)[0], board: before)
        #expect(unseen.needsYou(board: before, chat: [], now: BoardSamples.noon).isEmpty)
        #expect(unseen.needsYou(board: after, chat: [], now: BoardSamples.noon).map(\.key) == ["waiting|c"])
    }

    /// Clear all empties the list, a stale watcher and a new card that waits on a choice too, and
    /// a later watcher run that goes stale again comes back. The read marks are saved, and marks
    /// for cards gone from the board drop.
    @Test func clearAllEmptiesTheListAndIsSaved() throws {
        var unseen = Unseen()
        unseen.add([.newCard(card: "a"), .chloeChat(message: "m")])
        let a = BoardSamples.card("a", extra: #", "choices": ["Yes"]"#)
        let board = BoardSamples.board([a, BoardSamples.card("f", status: "failed")], watcher: nil)
        #expect(unseen.needsYou(board: board, chat: [], now: BoardSamples.noon).count == 4)
        unseen.markAllRead(board: board, chat: [], now: BoardSamples.noon)
        #expect(unseen.needsYou(board: board, chat: [], now: BoardSamples.noon).isEmpty && unseen.count == 0)
        let saved = try JSONDecoder().decode(Unseen.self, from: JSONEncoder().encode(unseen))
        #expect(saved.needsYou(board: board, chat: [], now: BoardSamples.noon).isEmpty)
        let ranAgain = BoardSamples.board([a, BoardSamples.card("f", status: "failed")], watcher: "2026-12-07T09:00:00Z")
        #expect(saved.needsYou(board: ranAgain, chat: [], now: BoardSamples.noon).map(\.key) == ["stale"])
        var pruned = saved
        pruned.keep(onlyCurrent: [], board: BoardSamples.board([], watcher: nil))
        #expect(Set(pruned.needsYou(board: board, chat: [], now: BoardSamples.noon).map(\.key)) == ["waiting|a", "waiting|f"])
    }
}
