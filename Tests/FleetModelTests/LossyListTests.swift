import Foundation
import Testing
@testable import FleetModel

struct LossyListTests {
    @Test func oneBadRecordOfEachKindLeavesTheRestLoaded() throws {
        let json = #"""
        {"now": "2026-12-08T18:00:00Z", "replying": {},
         "cards": [{"id": "good", "title": "Good", "source": "other", "created": "2026-12-08T10:00:00Z", "status": "open"},
                   {"id": "no-title", "source": "other", "created": "2026-12-08T10:00:00Z", "status": "open"}],
         "attack": {"items": [{"card": "good", "title": "Do it"}, {"card": "good", "title": 7}],
                    "waiting": [{"person": "Robin", "what": "Order form", "since": "2026-12-01"},
                                {"who": "Dana", "what": "A reply", "context": "c", "url": "u", "card": "good"}],
                    "later": [{"why": "no title"}]}}
        """#
        let board = try JSONDecoder().decode(BoardSnapshot.self, from: Data(json.utf8))
        #expect(board.cards.map(\.id) == ["good"])
        #expect(board.attack?.items?.count == 1 && board.attack?.waiting?.map(\.person) == ["Robin"] && board.attack?.later == [])
        #expect(board.skipped == ["Couldn't read card 2 (no-title): missing title",
                                  "Couldn't read Quest log item 2 (good): title has the wrong type",
                                  "Couldn't read waiting item 2 (Dana): missing person",
                                  "Couldn't read later item 1: missing title"])
    }

    @Test func aBadChatMessageIsLeftOut() throws {
        let json = #"{"messages": [{"id": "a", "at": "2026-12-08T10:00:00Z", "from": "kade", "text": "hi"}, {"id": "b", "from": "chloe", "text": "no time"}]}"#
        let chat = try JSONDecoder().decode(ChatLog.self, from: Data(json.utf8))
        #expect(chat.messages.map(\.id) == ["a"] && chat.skipped == ["Couldn't read chat message 2 (b): missing at"])
    }

    @Test func aBrokenBoardStillFailsAsAWhole() {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(BoardSnapshot.self, from: Data(#"{"cards": []}"#.utf8)) }
        #expect(BoardStatus.skippedBanner(["Couldn't read card 2: missing title", "x"]) == "Couldn't read card 2: missing title (and 1 more). The rest of the board loaded.")
    }
}
