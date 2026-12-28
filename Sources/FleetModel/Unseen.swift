import Foundation

/// New cards and the agent's replies that the user has not opened in the app yet: the badge count, and
/// the newest of them at the top of the menu bar menu.
public struct Unseen: Codable, Equatable, Sendable {
    /// Event key to where opening it happens.
    private var items: [String: BoardTarget] = [:]
    /// Event key to when it arrived, as a running number: higher is newer.
    private var order: [String: Int] = [:]
    private var next = 0
    /// What the user marked read that would otherwise stay on the list: a card waiting on him, by
    /// the card's `updated` stamp when he marked it, and a stale watcher (key `stale`) by its
    /// last run. A changed stamp brings it back.
    private var read: [String: String] = [:]

    public init() {}

    enum CodingKeys: String, CodingKey { case items, order, next, read }

    /// A count saved before the menu listed items has no order. Those keep their key order.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([String: BoardTarget].self, forKey: .items)
        order = try c.decodeIfPresent([String: Int].self, forKey: .order) ?? [:]
        next = try c.decodeIfPresent(Int.self, forKey: .next) ?? 0
        read = try c.decodeIfPresent([String: String].self, forKey: .read) ?? [:]
    }

    public var count: Int { items.count }

    /// Counts new cards, chat replies and card replies. Failed sends and the watcher are not unseen items.
    public mutating func add(_ events: [BoardEvent]) {
        for event in events {
            switch event {
            case .newCard(let card), .cardReply(let card, _): items[event.key] = .card(card)
            case .chloeChat: items[event.key] = .chat
            case .sendFailed, .watcherStale: continue
            }
            order[event.key] = next
            next += 1
        }
    }

    /// Opening a card clears it and its replies. Opening the chat clears every chat reply.
    public mutating func open(_ target: BoardTarget) {
        items = items.filter { $0.value != target }
        order = order.filter { items[$0.key] != nil }
    }

    /// Drops what no longer holds, such as a card closed from the phone, and read marks for
    /// cards no longer on the board.
    public mutating func keep(onlyCurrent events: [BoardEvent], board: BoardSnapshot? = nil) {
        let current = Set(events.map(\.key))
        items = items.filter { current.contains($0.key) }
        order = order.filter { items[$0.key] != nil }
        if let board {
            let ids = Set(board.cards.map(\.id))
            read = read.filter { $0.key == Self.staleKey || ids.contains($0.key) }
        }
    }

    /// The user marked one bell item read. An unseen item goes, as if opened. Its card, if it waits
    /// on him, or a stale watcher, stays off the list until it changes.
    public mutating func markRead(_ entry: Entry, board: BoardSnapshot?) {
        items[entry.key] = nil
        order[entry.key] = nil
        if entry.key == Self.staleKey {
            read[Self.staleKey] = Self.stamp(stale: board)
        } else if case .card(let id)? = entry.target, let card = board?.cards.first(where: { $0.id == id }) {
            read[id] = Self.stamp(card)
        }
    }

    /// Clear all: every item on the list is marked read.
    public mutating func markAllRead(board: BoardSnapshot?, chat: [ChatMessage], now: Date) {
        for entry in needsYou(board: board, chat: chat, now: now) { markRead(entry, board: board) }
    }

    static let staleKey = "stale"
    private static func stamp(_ card: Card) -> String { card.updated ?? card.created }
    private static func stamp(stale board: BoardSnapshot?) -> String { board?.watcherLastRun ?? "never" }

    /// One item that needs the user, as the menu bar menu and the title bar bell list it.
    public struct Entry: Equatable, Sendable {
        /// Which item it is, for marking it read: its event key, `waiting|<card>` or `stale`.
        public var key: String
        public var title: String
        /// What it is: "New card", "The agent replied on the card", "The agent in chat", "Waiting on your
        /// choice", "Send failed", "Watcher or check failing" or when the watcher last ran.
        public var kind: String
        /// Nil brings the board forward as it is (a stale watcher has no card).
        public var target: BoardTarget?
    }

    /// What needs the user: the unseen items, newest first, then the open cards that wait on him
    /// whatever he has seen (a failed send, a failing watcher source or check, a choice to
    /// make), newest first, then a stale watcher. A card shows once.
    public func needsYou(board: BoardSnapshot?, chat: [ChatMessage], now: Date) -> [Entry] {
        let cards = Dictionary((board?.cards ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let keys = items.keys.sorted { (order[$0] ?? -1, $1) > (order[$1] ?? -1, $0) }
        var entries: [Entry] = keys.compactMap { key in
            guard let target = items[key] else { return nil }
            let parts = key.split(separator: "|", maxSplits: 2).map(String.init)
            switch parts.first {
            case "card": return Entry(key: key, title: Self.short(cards[parts[1]]?.title ?? parts[1]), kind: "New card", target: target)
            case "reply": return Entry(key: key, title: Self.short(cards[parts[1]]?.title ?? parts[1]), kind: "\(AgentName.current) replied on the card", target: target)
            case "chat":
                let text = chat.first { $0.id == parts[1] }?.text ?? "A reply from \(AgentName.midSentence)"
                return Entry(key: key, title: Self.short(text), kind: "\(AgentName.current) in chat", target: target)
            default: return nil
            }
        }
        let listed = Set(entries.compactMap(\.target))
        let waiting = (board?.cards ?? []).filter { BoardEvents.isOpen($0) && !listed.contains(.card($0.id)) && read[$0.id] != Self.stamp($0) }
            .compactMap { card in Self.waitingKind(card).map { (card, $0) } }
            .sorted { ($0.0.updated ?? $0.0.created) > ($1.0.updated ?? $1.0.created) }
        entries += waiting.map { Entry(key: "waiting|\($0.0.id)", title: Self.short($0.0.title), kind: $0.1, target: .card($0.0.id)) }
        if let board, BoardEvents.isStale(lastRun: board.watcherLastRun, now: now), read[Self.staleKey] != Self.stamp(stale: board) {
            entries.append(Entry(key: Self.staleKey, title: "The watcher is stale", kind: board.watcherLastRun.map { "Last ran \($0)" } ?? "It has not reported a run", target: nil))
        }
        return entries
    }

    /// Why an open card waits on the user even once seen, or nil when it does not.
    static func waitingKind(_ card: Card) -> String? {
        if card.status == .known(.failed) || (card.drafts ?? []).contains(where: { $0.status == .known(.failed) }) { return "Send failed" }
        if card.source == .known(.watcher) { return "Watcher or check failing" }
        if !(card.choices ?? []).isEmpty, card.choice == nil { return "Waiting on your choice" }
        return nil
    }

    /// One line of at most 60 characters.
    static func short(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.count > 60 ? String(line.prefix(59)) + "\u{2026}" : line
    }

    /// The badge text: nothing at zero, and "99+" past 99.
    public static func badge(_ count: Int) -> String? {
        count == 0 ? nil : count > 99 ? "99+" : String(count)
    }
}

public enum QuestLog {
    /// The first open items of today's Quest log, in its order, as the board's Quest log view shows them.
    public static func top(_ board: BoardSnapshot, limit: Int = 5) -> [(card: String, title: String)] {
        let open = Dictionary(board.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let items = board.attack?.items ?? []
        return items.compactMap { item -> (card: String, title: String)? in
            guard let id = item.card, let card = open[id], BoardEvents.isOpen(card) else { return nil }
            return (id, item.title)
        }
        .prefix(limit).map { $0 }
    }
}
