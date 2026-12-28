import FleetModel
import Foundation
import Testing

struct StopTests {
    @Test func stopShowsWhileTheDotsOrQueuedShow() throws {
        let fromUser = try JSONDecoder().decode([ChatMessage].self, from: Data(#"[{"id":"a","at":"2026-12-07T00:00:00Z","from":"user","text":"hi"}]"#.utf8))
        let fromChloe = try JSONDecoder().decode([ChatMessage].self, from: Data(#"[{"id":"b","at":"2026-12-07T00:00:00Z","from":"chloe","text":"hi"}]"#.utf8))
        #expect(StopTarget.target(.chat, cardID: nil, chat: fromUser, replying: [:]) == .chat)
        #expect(StopTarget.target(.chat, cardID: nil, chat: fromChloe, replying: [:]) == nil)
        #expect(StopTarget.target(.card("c1"), cardID: "c1", chat: fromUser, replying: ["c1": false]) == .note(cardID: "c1"))
        #expect(StopTarget.target(.card("c1"), cardID: "c1", chat: [], replying: ["c1": true]) == nil)
        #expect(StopTarget.target(.card("c1"), cardID: "c1", chat: [], replying: [:]) == nil)
    }

    @Test func linesSayWhatHappened() {
        #expect(StopTarget.chat.line(for: StopResult(ok: true, stopped: true)) == "Stopped. \(AgentName.current) got Esc in the chat window.")
        #expect(StopTarget.chat.line(for: StopResult(ok: true, stopped: false, repeated: true)) == nil)
        #expect(StopTarget.chat.line(for: StopResult(ok: true, stopped: false))?.contains("not open") == true)
        #expect(StopTarget.note(cardID: "c").line(for: StopResult(ok: true, cancelled: 1)) == "Note cancelled before \(AgentName.midSentence) had it.")
        #expect(StopTarget.note(cardID: "c 1").path == "/api/cards/c%201/reply/cancel")
    }
}
