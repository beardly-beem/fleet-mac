import Foundation
import Testing
@testable import FleetModel
@testable import FleetUI

@MainActor
struct BoardModelTests {
    static let now = try! Date("2026-12-07T19:00:00Z", strategy: .iso8601)
    static func board() throws -> BoardSnapshot {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/api/cards.json")
        return try JSONDecoder().decode(BoardSnapshot.self, from: Data(contentsOf: url))
    }

    func model() throws -> BoardModel {
        let m = BoardModel(view: nil, chatSeen: nil, now: { Self.now })
        m.apply(board: try Self.board(), chat: [])
        return m
    }

    @Test func startsOnTheQuestLogWithItsFirstCard() throws {
        let m = try model()
        #expect(m.view == .quest && m.selection == .card("fx-slack-thread"))
    }

    @Test func tellChloeFoldsTheSidebarOnlyInANarrowWindow() throws {
        let m = try model()
        #expect(m.inspectorAvailable && !m.railShown)
        m.windowNarrow = true
        #expect(m.railShown && !m.sidebarRail)
        m.select(.chat)
        #expect(m.railShown && !m.inspectorAvailable)
        m.showInspector = false
        #expect(!m.railShown)
        m.sidebarRail = true
        m.windowNarrow = false
        #expect(m.railShown)
    }

    @Test func openingACardShowsItsOwnView() throws {
        let m = try model()
        for v in BoardView.allCases { m.show(v) }
        m.open(card: "fx-big-brief")
        #expect(m.view == .everything && m.selection == .card("fx-big-brief") && m.focus == .detail)
        let rows = m.sections.flatMap(\.rows)
        #expect(rows.allSatisfy { if case .card = $0 { true } else { false } })
    }

    @Test func openingTheChatShowsWhatTheAppHasAndRefreshesBehindIt() throws {
        let m = try model()
        let chat = try ["a", "b"].map { try JSONDecoder().decode(ChatMessage.self, from: Data(#"{"id": "\#($0)", "at": "2026-12-07T11:00:00Z", "from": "chloe", "text": "\#($0)"}"#.utf8)) }
        m.apply(board: try Self.board(), chat: chat)
        var refreshes = 0
        m.onRefresh = { refreshes += 1 }
        m.perform(.openChat)
        #expect(m.detail == .chat(chat.map(Message.init)) && refreshes == 1)
    }

    @Test func aRefetchKeepsViewSelectionAndOrder() throws {
        let m = try model()
        m.show(.everything)
        m.select(.card("fx-legacy"))
        let order = m.rowSelections
        m.apply(board: try Self.board(), chat: [])
        #expect(m.view == .everything && m.selection == .card("fx-legacy") && m.rowSelections == order)
    }

    /// Moves between cards in one list are visits, by arrow key or by a row click.
    @Test func backWalksEveryCardOpenedInTheSameList() throws {
        let m = try model()
        m.show(.everything)
        let rows = Array(m.rowSelections.prefix(3))
        m.perform(.nextCard)
        m.select(rows[2])
        #expect(m.goBack() && m.selection == rows[1])
        #expect(m.goBack() && m.selection == rows[0] && m.view == .everything)
        #expect(m.goForward() && m.selection == rows[1])
    }

    @Test func theRememberedViewWins() throws {
        let m = BoardModel(view: .waiting, chatSeen: nil, now: { Self.now })
        m.apply(board: try Self.board(), chat: [])
        #expect(m.view == .waiting && m.selection?.cardID == nil && m.selection != nil)
    }

    /// A drag saves its width, held to the panel's range, and the same width saves nothing.
    @Test func aDraggedTellChloeWidthIsKeptInItsRange() throws {
        let m = try model()
        var saved: [CGFloat] = []
        m.onTellChloeWidth = { saved.append($0) }
        m.tellChloeDragged(to: 400)
        m.tellChloeDragged(to: 400.4)
        m.tellChloeDragged(to: 900)
        m.tellChloeDragged(to: 100)
        #expect(saved == [400, TellChloeWidth.range.upperBound, TellChloeWidth.range.lowerBound] && m.tellChloeWidth == 260)
    }
}
