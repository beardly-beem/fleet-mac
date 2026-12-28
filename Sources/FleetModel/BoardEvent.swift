import Foundation

/// Something on the board that may need the user: each one is announced once and counted as
/// unseen until he opens it.
public enum BoardEvent: Hashable, Sendable {
    /// An open card.
    case newCard(card: String)
    /// A chat message from the agent.
    case chloeChat(message: String)
    /// The agent's reply on a card's Tell panel thread.
    case cardReply(card: String, at: String)
    /// A send that failed, on the card or on one of its drafts. `attempt` tells two failures apart.
    case sendFailed(card: String, item: Int?, attempt: String)
    /// The watcher has not run for a while, so new items are not arriving.
    case watcherStale(lastRun: String?)

    /// A stable key, the same on every fetch and every launch.
    public var key: String {
        switch self {
        case .newCard(let card): "card|\(card)"
        case .chloeChat(let message): "chat|\(message)"
        case .cardReply(let card, let at): "reply|\(card)|\(at)"
        case .sendFailed(let card, let item, let attempt): "failed|\(card)|\(item.map(String.init) ?? "card")|\(attempt)"
        case .watcherStale(let lastRun): "stale|\(lastRun ?? "never")"
        }
    }

    /// The card the event is about, if any.
    public var card: String? {
        switch self {
        case .newCard(let card), .cardReply(let card, _), .sendFailed(let card, _, _): card
        case .chloeChat, .watcherStale: nil
        }
    }

    /// A reply the user is reading as it lands: the agent's chat message with the chat in front, or its
    /// Tell panel reply with that card open. It gets no banner and no chime.
    public func isRead(lookingAt target: BoardTarget?) -> Bool {
        switch (self, target) {
        case (.chloeChat, .chat?): true
        case (.cardReply(let card, _), .card(let open)?): card == open
        default: false
        }
    }
}

public enum BoardEvents {
    /// The board's banner shows after this long without a watcher run, and so does the app.
    public static let staleAfter: TimeInterval = 15 * 60

    /// Every event that holds in this snapshot. Snoozed and closed cards hold none.
    public static func current(board: BoardSnapshot, chat: [ChatMessage], now: Date) -> [BoardEvent] {
        var events: [BoardEvent] = []
        for card in board.cards where isOpen(card) {
            events.append(.newCard(card: card.id))
            events += (card.thread ?? []).map { .cardReply(card: card.id, at: $0.at) }
            let attempt = card.log?.last?.at ?? ""
            if card.status == .known(.failed) {
                events.append(.sendFailed(card: card.id, item: nil, attempt: attempt))
            }
            for (i, draft) in (card.drafts ?? []).enumerated() where draft.status == .known(.failed) {
                events.append(.sendFailed(card: card.id, item: i, attempt: attempt))
            }
        }
        events += chat.filter { $0.from == .known(.chloe) }.map { .chloeChat(message: $0.id) }
        if isStale(lastRun: board.watcherLastRun, now: now) {
            events.append(.watcherStale(lastRun: board.watcherLastRun))
        }
        return events
    }

    /// Open as the board means it: needs the user, sending, or failed.
    public static func isOpen(_ card: Card) -> Bool {
        card.status.known.map { [.open, .sending, .failed].contains($0) } ?? false
    }

    static func isStale(lastRun: String?, now: Date) -> Bool {
        guard let lastRun, let date = try? Date(lastRun, strategy: .iso8601) else { return true }
        return now.timeIntervalSince(date) > staleAfter
    }
}
