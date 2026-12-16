import Foundation
import Testing
@testable import FleetModel

struct ApprovalTests {
    private static let card = try! JSONDecoder().decode(Card.self, from: Data(#"""
    {"id": "c", "title": "t", "source": "other", "created": "2026-12-07T10:00:00Z", "status": "open",
     "draft": {"kind": "slack", "body": "b", "draft_sha256": "h0"},
     "drafts": [{"kind": "slack", "body": "x", "draft_sha256": "h1"}, {"kind": "slack", "body": "y", "draft_sha256": "h2"}]}
    """#.utf8))

    private func json(_ request: SendRequest?) throws -> String {
        String(decoding: try JSONEncoder().encode(try #require(request)), as: UTF8.self)
    }

    @Test func aSendNamesTheHashesKadeSaw() throws {
        #expect(try json(SendRequest(card: Self.card, scope: .draft)) == #"{"draft_sha256":"h0"}"#)
        #expect(try json(SendRequest(card: Self.card, scope: .item(1))).contains(#""draft_sha256":"h2""#))
        #expect(try json(SendRequest(card: Self.card, scope: .all)).contains(#""draft_sha256":["h1","h2"]"#))
    }

    @Test func noHashMeansNoSignedSend() throws {
        var card = Self.card
        card.draft?.draftSHA256 = nil
        #expect(SendRequest(card: card, scope: .draft) == nil)
        #expect(SendRequest(card: Self.card, scope: .item(5)) == nil)
    }

    @Test func eachRefusalReadsDifferently() {
        let all: [ApprovalRefusal] = [.touchIDCancelled, .touchIDFailed("x"), .signatureRefused, .draftChanged,
                                      .expired, .replayed, .unsigned, .noKeyPinned, .serverNotReady]
        #expect(Set(all.map(\.message)).count == all.count)
        #expect(ApprovalRefusal(serverReason: "draft_changed") == .draftChanged)
        #expect(ApprovalRefusal(serverReason: "forbidden") == nil)
    }

    private static func board(approval: Bool) -> BoardSnapshot {
        let settings = approval ? #", "api_version": 1, "approval": {"mode": "verify", "signed_choices": ["Push and open draft PR"]}"# : ""
        let json = #"""
        {"now": "2026-12-07T12:00:00Z", "replying": {}\#(settings), "cards": [
          {"id": "c", "title": "Reply to Ana", "source": "slack", "created": "2026-12-07T10:00:00Z", "status": "open",
           "choices": ["Push and open draft PR", "Later"],
           "draft": {"kind": "slack", "channel_label": "#team", "thread_ts": "1.2", "body": "Shipped.\nThanks.", "draft_sha256": "h0"}}]}
        """#
        return try! JSONDecoder().decode(BoardSnapshot.self, from: Data(json.utf8))
    }

    @Test func theTouchIDPromptNamesTheTargetAndSignsTheHashShown() {
        guard case .send("c", let request, let reason) = ApprovalPlan.plan(board: Self.board(approval: true), cardID: "c", action: "send", body: [:]) else {
            Issue.record("not a send"); return
        }
        #expect(request.hashes == ["h0"])
        #expect(reason == "send a Slack message to #team in its thread")
    }

    @Test func severalDraftsAreCountedOnTheirTarget() throws {
        let card = try JSONDecoder().decode(Card.self, from: Data(#"""
        {"id": "p", "title": "Review replies", "source": "github", "created": "2026-12-07T10:00:00Z", "status": "open",
         "drafts": [{"kind": "github", "repo": "o/r", "pr": 1234, "reply_to": 1, "body": "a"},
                    {"kind": "github", "repo": "o/r", "pr": 1234, "reply_to": 2, "body": "b", "status": "sent"},
                    {"kind": "github", "repo": "o/r", "pr": 1234, "reply_to": 3, "body": "c"},
                    {"kind": "github", "repo": "o/r", "pr": 1234, "reply_to": 4, "body": "d"}]}
        """#.utf8))
        #expect(TouchIDReason.send(card: card, scope: .all) == "send 3 replies on PR 1234")
        #expect(TouchIDReason.send(card: card, scope: .item(0)) == "send a reply on PR 1234")
    }

    @Test func onlyOutwardChoicesNeedTouchID() {
        let board = Self.board(approval: true)
        guard case .choose("c", "Push and open draft PR", _) = ApprovalPlan.plan(board: board, cardID: "c", action: "choose", body: ["choice": .string("Push and open draft PR")]) else {
            Issue.record("not a signed choice"); return
        }
        #expect(ApprovalPlan.plan(board: board, cardID: "c", action: "choose", body: ["choice": .string("Later")]) == .passThrough)
    }

    @Test func aServerWithoutApprovalsKeepsThePageAsItWas() {
        #expect(ApprovalPlan.plan(board: Self.board(approval: false), cardID: "c", action: "send", body: [:]) == .passThrough)
    }
}
