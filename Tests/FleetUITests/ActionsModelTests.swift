import Foundation
import Testing
@testable import FleetModel
@testable import FleetUI

@MainActor
struct ActionsModelTests {
    /// A runner that holds each request until released, and counts what reached it.
    @MainActor final class Gate {
        var calls: [CardAction] = []
        var waiting: [CheckedContinuation<Void, Never>] = []
        func run(_ action: CardAction) async -> ActionOutcome {
            calls.append(action)
            await withCheckedContinuation { waiting.append($0) }
            return .done(.init(ok: true))
        }
        func release() { waiting.forEach { $0.resume() }; waiting = [] }
    }

    @Test func aSecondClickWhileARequestRunsDoesNothing() async throws {
        let m = try BoardModelTests().model()
        let gate = Gate()
        m.actions.runner = { action, _ in await gate.run(action) }
        let first = Task { await m.actions.run(.done, on: "fx-email-new") }
        try await Task.sleep(for: .milliseconds(20))
        await m.actions.run(.done, on: "fx-email-new")
        #expect(gate.calls.count == 1 && m.actions.busy("fx-email-new", .done))
        // A refresh during the slow request keeps the buttons disabled.
        m.apply(board: try BoardModelTests.board(), chat: [])
        #expect(m.actions.busy("fx-email-new", .done))
        gate.release()
        await first.value
        #expect(!m.actions.busy("fx-email-new", .done))
    }

    @Test func errorsShowWhereTheBoardShowsThem() async throws {
        let m = try BoardModelTests().model()
        m.actions.runner = { _, _ in .failed("card is sent, not open") }
        await m.actions.run(.choose("Retry"), on: "c")
        await m.actions.run(.snooze(until: .now), on: "c")
        #expect(m.actions.message(.choice("c")) == "card is sent, not open")
        #expect(m.actions.message(.controls("c")) == "card is sent, not open")
        #expect(m.actions.message(.drafts("c")) == nil)
    }

    /// The user's note from the Phase 4 check: no confirm sheets, a choice acts at once.
    @Test func aChoiceFromTheKeyboardActsAtOnce() async throws {
        let m = try BoardModelTests().model()
        var chosen: [CardAction] = []
        m.actions.runner = { a, _ in chosen.append(a); return .done(.init(ok: true)) }
        m.select(.card("fx-watcher"))
        #expect(m.perform(.choose(1)))
        for _ in 0..<100 where chosen.isEmpty { await Task.yield() }
        #expect(chosen == [.choose("Retry")])
    }

    @Test func aSentMessageClearsTheBoxAndSaysWhenChloeGetsIt() async throws {
        let m = try BoardModelTests().model()
        var sent: [(String, [FleetModel.Attachment])] = []
        m.actions.chatRunner = { sent.append(($0, $1)); return .done(.init(ok: true, delivered: false)) }
        m.actions.setText("  hello  ", for: .chat)
        await m.actions.sendMessage(.chat, toCard: nil)
        #expect(sent.map(\.0) == ["hello"] && m.actions.composer(.chat).text.isEmpty)
        #expect(m.actions.message(.composer(.chat)) == Conversation.notDeliveredInChat)
    }

    /// Between the send's answer and the fetch that brings the user's message, the dots stay.
    @Test func theDotsHoldUntilTheBoardHasTheMessage() async throws {
        let m = try BoardModelTests().model()
        m.actions.chatRunner = { _, _ in .done(.init(ok: true)) }
        m.actions.setText("Any news?", for: .chat)
        await m.actions.sendMessage(.chat, toCard: nil)
        let before: [Message] = []
        #expect(m.actions.replyState(before, for: .chat, board: nil) == .sending)
        let copy = Message(fromChloe: false, at: Date().formatted(.iso8601), text: "Any news?", files: [])
        #expect(m.actions.replyState([copy], for: .chat, board: .chloeHasIt) == .chloeHasIt)
        #expect(m.actions.withPending([copy], for: .chat) == [copy])
    }

    @Test func aFailedMessageKeepsItsTextAndFiles() async throws {
        let m = try BoardModelTests().model()
        m.actions.runner = { _, _ in .failed("empty reply") }
        let key = WaitingKey(person: "Robin", what: "x")
        m.actions.setText("still here", for: .waiting(key))
        m.actions.attach([FleetModel.Attachment(name: "a.png", data: Data([1]))], to: .waiting(key))
        await m.actions.sendMessage(.waiting(key), toCard: "c")
        #expect(m.actions.composer(.waiting(key)).text == "still here" && m.actions.composer(.waiting(key)).files.count == 1)
        #expect(m.actions.message(.composer(.waiting(key))) == "empty reply")
    }

    @Test func unsentTextIsKeptPerConversation() throws {
        let m = try BoardModelTests().model()
        m.actions.setText("for the chat", for: .chat)
        m.actions.setText("for the card", for: .card("fx-watcher"))
        #expect(m.actions.composer(.chat).text == "for the chat" && m.actions.composer(.card("fx-watcher")).text == "for the card")
    }
}
