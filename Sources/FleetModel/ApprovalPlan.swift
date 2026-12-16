import Foundation

/// What the app does with a send or a choice, from the native board or the board page. There is
/// no confirm in the app: Touch ID is the confirm, and its prompt names the exact target.
public enum ApprovalPlan: Equatable, Sendable {
    /// Not one that needs Touch ID, or the server does not check approvals: the page posts it as before.
    case passThrough
    /// `reason` completes the Touch ID prompt's "Chloe is trying to ...".
    case send(cardID: String, SendRequest, reason: String)
    case choose(cardID: String, choice: String, reason: String)
    case refuse(ApprovalRefusal)

    /// Decides from the board as the server serves it now, so the hashes signed are those of the
    /// drafts the prompt names. `body` is what the page posts for it.
    public static func plan(board: BoardSnapshot, cardID: String, action: String, body: [String: JSONValue]) -> ApprovalPlan {
        guard let settings = board.approval else { return .passThrough }
        guard let card = board.cards.first(where: { $0.id == cardID }) else { return .refuse(.draftChanged) }
        switch action {
        case "send":
            let scope: SendScope = if case .bool(true) = body["all"] { .all }
                else if case .number(let i) = body["index"] { .item(Int(i)) }
                else { .draft }
            guard let request = SendRequest(card: card, scope: scope) else { return .refuse(.serverNotReady) }
            return .send(cardID: cardID, request, reason: TouchIDReason.send(card: card, scope: scope))
        case "choose":
            guard case .string(let choice) = body["choice"], settings.signedChoices.contains(choice) else { return .passThrough }
            return .choose(cardID: cardID, choice: choice, reason: "choose \u{201C}\(choice)\u{201D} on \(card.title)")
        default:
            return .passThrough
        }
    }
}

/// The Touch ID prompt's text for a send: what goes out and where, so the prompt itself is the
/// confirm. macOS shows it as "Chloe is trying to <reason>."
public enum TouchIDReason {
    /// "send a Slack message to #team", "send 3 replies on PR 1234", "send 2 drafts from <card>".
    public static func send(card: Card, scope: SendScope) -> String {
        let drafts: [Draft] = switch scope {
        case .draft: card.draft.map { [$0] } ?? []
        case .item(let i): card.drafts.map { $0.indices.contains(i) ? [$0[i]] : [] } ?? []
        case .all: (card.drafts ?? []).filter { $0.status != .known(.sent) }
        }
        let parts = drafts.map(describe)
        guard let first = parts.first else { return "send from \(card.title)" }
        if parts.count == 1 { return "send \(first.one) \(first.target)" }
        let sameTarget = parts.allSatisfy { $0.target == first.target }
        if sameTarget && parts.allSatisfy({ $0.many == first.many }) { return "send \(parts.count) \(first.many) \(first.target)" }
        return sameTarget ? "send \(parts.count) drafts \(first.target)" : "send \(parts.count) drafts from \(card.title)"
    }

    /// One draft as "a reply" / "replies" and its target, "on PR 1234".
    private static func describe(_ d: Draft) -> (one: String, many: String, target: String) {
        switch d.kind {
        case .known(.slack):
            return ("a Slack message", "Slack messages", "to \(d.channelLabel ?? d.channelID ?? "Slack")" + (d.threadTS == nil ? "" : " in its thread"))
        case .known(.emailNew):
            let cc = d.cc ?? []
            return ("an email", "emails", "to \((d.to ?? []).joined(separator: ", "))" + (cc.isEmpty ? "" : " cc \(cc.joined(separator: ", "))"))
        case .known(.emailReply):
            let to = "to \(d.toLabel ?? "the thread")"
            return d.replyAll == true ? ("a reply-all email", "reply-all emails", to) : ("an email reply", "email replies", to)
        case .known(.github):
            let target = "on PR \(d.pr.map(String.init) ?? "?")"
            if d.replyTo != nil { return ("a reply", "replies", target) }
            return d.path != nil ? ("a review comment", "review comments", target) : ("a comment", "comments", target)
        case .known(.text), .unknown:
            return ("a draft", "drafts", "")
        }
    }
}
