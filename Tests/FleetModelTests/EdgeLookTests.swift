import Foundation
import Testing
@testable import FleetModel

struct EdgeLookTests {
    private static func card(status: String = "open", effort: String? = nil) -> Card {
        let effortField = effort.map { #", "effort": "\#($0)""# } ?? ""
        return try! JSONDecoder().decode(Card.self, from: Data(#"{"id": "c", "title": "t", "source": "other", "created": "2026-12-07T10:00:00Z", "status": "\#(status)"\#(effortField)}"#.utf8))
    }

    @Test func theLineTakesTheCardsEffort() {
        #expect(EdgeLook(card: Self.card(effort: "quick"), actionRunning: false, reply: nil) == EdgeLook(effort: .quick))
        #expect(EdgeLook(card: Self.card(effort: "focus"), actionRunning: false, reply: nil) == EdgeLook(effort: .focus))
        #expect(EdgeLook(card: Self.card(), actionRunning: false, reply: nil) == .plain)
        #expect(EdgeLook(card: Self.card(effort: "someday"), actionRunning: false, reply: nil) == .plain)
    }

    @Test func workingWhileAnActionRunsTheBoardSendsOrChloeHasANote() {
        let quick = Self.card(effort: "quick")
        #expect(EdgeLook(card: quick, actionRunning: true, reply: nil).working)
        #expect(EdgeLook(card: Self.card(status: "sending"), actionRunning: false, reply: nil).working)
        #expect(EdgeLook(card: quick, actionRunning: false, reply: .sending).working)
        #expect(EdgeLook(card: quick, actionRunning: false, reply: .chloeHasIt).working)
        // A note the agent has not picked up yet is waiting, not work.
        #expect(!EdgeLook(card: quick, actionRunning: false, reply: .queued).working)
        #expect(!EdgeLook(card: Self.card(status: "sent"), actionRunning: false, reply: nil).working)
    }

    @Test func anyActionOnTheCardCountsAsRunning() {
        var f = InFlight()
        _ = f.begin(.init("c", .choose))
        #expect(f.busy("c") && !f.busy("d"))
        f.end(.init("c", .choose))
        #expect(!f.busy("c"))
    }
}
