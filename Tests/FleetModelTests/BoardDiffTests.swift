import Foundation
import Testing
@testable import FleetModel

struct BoardEventsTests {
    @Test func openCardsRepliesFailuresAndChloeChat() {
        let board = BoardSamples.board([
            BoardSamples.card("a", extra: #", "thread": [{"at": "2026-12-07T11:00:00Z", "text": "done"}]"#),
            BoardSamples.card("b", status: "failed", extra: #", "log": [{"at": "2026-12-07T11:30:00Z", "what": "send failed"}]"#),
            BoardSamples.card("c", extra: #", "drafts": [{"kind": "text", "body": "x"}, {"kind": "slack", "body": "y", "status": "failed"}]"#),
        ])
        let chat = BoardSamples.chat([("m1", "user"), ("m2", "chloe")])
        let events = Set(BoardEvents.current(board: board, chat: chat, now: BoardSamples.noon))
        #expect(events == [
            .newCard(card: "a"), .cardReply(card: "a", at: "2026-12-07T11:00:00Z"),
            .newCard(card: "b"), .sendFailed(card: "b", item: nil, attempt: "2026-12-07T11:30:00Z"),
            .newCard(card: "c"), .sendFailed(card: "c", item: 1, attempt: ""),
            .chloeChat(message: "m2"),
        ])
    }

    @Test func snoozedAndClosedCardsHoldNoEvents() {
        let reply = #", "thread": [{"at": "2026-12-07T11:00:00Z", "text": "done"}]"#
        let board = BoardSamples.board(["snoozed", "done", "dismissed", "sent"].map { BoardSamples.card($0, status: $0, extra: reply) })
        #expect(BoardEvents.current(board: board, chat: [], now: BoardSamples.noon).isEmpty)
    }

    @Test func watcherIsStaleAfterFifteenMinutes() {
        let fresh = BoardSamples.board([], watcher: "2026-12-07T11:50:00Z")
        let stale = BoardSamples.board([], watcher: "2026-12-07T11:40:00Z")
        let never = BoardSamples.board([], watcher: nil)
        #expect(BoardEvents.current(board: fresh, chat: [], now: BoardSamples.noon).isEmpty)
        #expect(BoardEvents.current(board: stale, chat: [], now: BoardSamples.noon) == [.watcherStale(lastRun: "2026-12-07T11:40:00Z")])
        #expect(BoardEvents.current(board: never, chat: [], now: BoardSamples.noon) == [.watcherStale(lastRun: nil)])
    }
}

struct BoardDiffTests {
    @Test func firstLookOnlyRecords() {
        var diff = BoardDiff()
        #expect(diff.absorb([.newCard(card: "a")], cardsOnBoard: ["a"]).isEmpty)
        #expect(diff.absorb([.newCard(card: "a"), .newCard(card: "b")], cardsOnBoard: ["a", "b"]) == [.newCard(card: "b")])
    }

    @Test func aRefetchPassesNothingOnTwice() {
        var diff = BoardDiff()
        _ = diff.absorb([], cardsOnBoard: [])
        let events: [BoardEvent] = [.newCard(card: "a"), .chloeChat(message: "m")]
        #expect(diff.absorb(events, cardsOnBoard: ["a"]).count == 2)
        #expect(diff.absorb(events, cardsOnBoard: ["a"]).isEmpty)
    }

    @Test func aSavedDiffSurvivesARelaunch() throws {
        var diff = BoardDiff()
        _ = diff.absorb([], cardsOnBoard: [])
        _ = diff.absorb([.newCard(card: "a")], cardsOnBoard: ["a"])
        var relaunched = try JSONDecoder().decode(BoardDiff.self, from: JSONEncoder().encode(diff))
        #expect(relaunched.absorb([.newCard(card: "a")], cardsOnBoard: ["a"]).isEmpty)
    }

    @Test func aSnoozedCardThatComesBackIsNotNew() {
        var diff = BoardDiff()
        _ = diff.absorb([], cardsOnBoard: [])
        _ = diff.absorb([.newCard(card: "a")], cardsOnBoard: ["a"])
        _ = diff.absorb([], cardsOnBoard: ["a"])  // snoozed: still on the board, no events
        #expect(diff.absorb([.newCard(card: "a")], cardsOnBoard: ["a"]).isEmpty)
    }

    @Test func aSecondFailureIsNew() {
        var diff = BoardDiff()
        _ = diff.absorb([.sendFailed(card: "a", item: nil, attempt: "1")], cardsOnBoard: ["a"])
        let again = BoardEvent.sendFailed(card: "a", item: nil, attempt: "2")
        #expect(diff.absorb([again], cardsOnBoard: ["a"]) == [again])
    }

    @Test func aNewStaleSpellIsNew() {
        var diff = BoardDiff()
        _ = diff.absorb([.watcherStale(lastRun: "t1")], cardsOnBoard: [])
        _ = diff.absorb([], cardsOnBoard: [])  // the watcher recovered
        #expect(diff.absorb([.watcherStale(lastRun: "t2")], cardsOnBoard: []) == [.watcherStale(lastRun: "t2")])
    }

    /// A reply on the chat or card in front of the user is read as it lands; anything else is not.
    @Test func aReplyOnWhatUserIsLookingAtIsRead() {
        #expect(BoardEvent.chloeChat(message: "m").isRead(lookingAt: .chat))
        #expect(BoardEvent.cardReply(card: "a", at: "t").isRead(lookingAt: .card("a")))
        #expect(!BoardEvent.cardReply(card: "a", at: "t").isRead(lookingAt: .card("b")))
        #expect(!BoardEvent.cardReply(card: "a", at: "t").isRead(lookingAt: .chat))
        #expect(!BoardEvent.chloeChat(message: "m").isRead(lookingAt: nil))
        #expect(!BoardEvent.newCard(card: "a").isRead(lookingAt: .card("a")))
    }
}
