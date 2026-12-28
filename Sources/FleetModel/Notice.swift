import Foundation

/// Where clicking a notification or a menu item takes the user.
public enum BoardTarget: Hashable, Sendable, Codable {
    case card(String)
    case chat
}

/// One macOS notification, worked out from a board event.
public struct Notice: Equatable, Sendable {
    /// The event key, so the system replaces rather than repeats a notice.
    public var id: String
    public var title: String
    public var body: String
    /// Nil opens the board as it is.
    public var target: BoardTarget?

    public init(id: String, title: String, body: String, target: BoardTarget?) {
        self.id = id
        self.title = title
        self.body = body
        self.target = target
    }
}

public enum NoticeRules {
    static let bodyLimit = 240

    /// The notification for an event, or nil when the event's card or message is gone. A notice
    /// about a card names it: its title in the title, its id at the start of the body.
    public static func notice(for event: BoardEvent, board: BoardSnapshot, chat: [ChatMessage]) -> Notice? {
        let card = event.card.flatMap { id in board.cards.first { $0.id == id } }
        switch event {
        case .newCard:
            guard let card else { return nil }
            let lead = [card.background, card.recommendation, card.found].compactMap { $0 }.first { !$0.isEmpty }
            return cardNotice(event, card, "New card:", lead)
        case .chloeChat(let id):
            guard let message = chat.first(where: { $0.id == id }) else { return nil }
            return Notice(id: event.key, title: "\(AgentName.current) replied in chat", body: short(message.text), target: .chat)
        case .cardReply(_, let at):
            guard let card, let reply = card.thread?.first(where: { $0.at == at }) else { return nil }
            return cardNotice(event, card, "\(AgentName.current) replied on", reply.text)
        case .sendFailed(_, let item, _):
            guard let card else { return nil }
            let error = item.flatMap { card.drafts?[safe: $0]?.error } ?? card.log?.last?.what ?? "no reason given"
            return cardNotice(event, card, "Send failed on", error)
        case .watcherStale(let lastRun):
            let since = lastRun.map { "The watcher last ran at \($0)." } ?? "The watcher has not reported a run."
            return Notice(id: event.key, title: "The watcher is stale",
                          body: "\(since) New Slack, email, calendar and GitHub items are not arriving.", target: nil)
        }
    }

    /// "<what> <card title>" over "Card <id>: <text>", opening the card.
    static func cardNotice(_ event: BoardEvent, _ card: Card, _ what: String, _ text: String?) -> Notice {
        let detail = text.map { ": " + $0.replacing("**", with: "") } ?? ""
        return Notice(id: event.key, title: short("\(what) \(card.title)"), body: short("Card \(card.id)\(detail)"), target: .card(card.id))
    }

    static func short(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return flat.count > bodyLimit ? String(flat.prefix(bodyLimit - 1)) + "…" : flat
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
