import Testing
@testable import FleetModel

struct NoticeRulesTests {
    let board = BoardSamples.board([
        BoardSamples.card("a", title: "Reply to Dana", extra: #", "background": "**Dana** asked twice.", "thread": [{"at": "t1", "text": "Done, see the draft"}]"#),
        BoardSamples.card("b", extra: #", "drafts": [{"kind": "slack", "body": "x", "status": "failed", "error": "channel not found"}]"#),
    ])
    let chat = BoardSamples.chat([("m1", "chloe")])

    @Test func eachKindOpensTheRightPlace() {
        let notice = { NoticeRules.notice(for: $0, board: board, chat: chat) }
        #expect(notice(.newCard(card: "a"))?.target == .card("a"))
        #expect(notice(.chloeChat(message: "m1"))?.target == .chat)
        #expect(notice(.cardReply(card: "a", at: "t1")) == Notice(
            id: "reply|a|t1", title: "\(AgentName.current) replied on Reply to Dana", body: "Card a: Done, see the draft", target: .card("a")))
        #expect(notice(.sendFailed(card: "b", item: 0, attempt: ""))?.body == "Card b: channel not found")
        #expect(notice(.watcherStale(lastRun: nil))?.target == nil)
    }

    @Test func everyCardNoticeNamesItsCard() {
        let new = NoticeRules.notice(for: .newCard(card: "a"), board: board, chat: chat)
        #expect(new?.title == "New card: Reply to Dana" && new?.body == "Card a: Dana asked twice.")
        #expect(NoticeRules.notice(for: .newCard(card: "b"), board: board, chat: chat)?.body == "Card b")
        #expect(NoticeRules.notice(for: .sendFailed(card: "b", item: 0, attempt: ""), board: board, chat: chat)?.title == "Send failed on b")
    }

    @Test func goneCardsAndMessagesGiveNoNotice() {
        #expect(NoticeRules.notice(for: .newCard(card: "zzz"), board: board, chat: chat) == nil)
        #expect(NoticeRules.notice(for: .chloeChat(message: "zzz"), board: board, chat: chat) == nil)
    }

    @Test func longTextIsShortened() {
        let text = String(repeating: "a", count: 500)
        #expect(NoticeRules.short(text).count == NoticeRules.bodyLimit)
        #expect(NoticeRules.short("one\ntwo") == "one two")
    }
}
