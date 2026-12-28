import Foundation

/// A small rounded label, in one of the board's chip colors.
public struct Chip: Hashable, Sendable {
    public enum Tone: Sendable, Hashable { case plain, blue, green, red, orange }

    public var text: String
    public var tone: Tone
    /// Set on a project chip whose project has a link.
    public var url: String?

    public init(_ text: String, _ tone: Tone = .plain, url: String? = nil) {
        self.text = text
        self.tone = tone
        self.url = url
    }
}

/// Where a Tell panel note on a card stands: the agent has it (dots), or it waits for the agent.
public enum ReplyState: Sendable, Hashable {
    case chloeHasIt
    case queued
    /// The user's message is on its way to the board.
    case sending

    public init?(cardID: String, replying: [String: Bool]) {
        guard let has = replying[cardID] else { return nil }
        self = has ? .chloeHasIt : .queued
    }

    /// What shows under the user's note. While it is on its way (sending, or sent and not yet back
    /// in the board's copy of the log) the dots show, so they never drop out between the send
    /// and the next fetch. Then the board's own state.
    public static func shown(sending: Bool, onItsWay: Bool, board: ReplyState?) -> ReplyState? {
        if sending { return .sending }
        return board ?? (onItsWay ? .sending : nil)
    }
}

public enum CardChips {
    public static let sourceNames: [String: String] = [
        "slack": "Slack", "gmail": "Email", "email": "Email", "github": "GitHub", "linear": "Linear",
        "calendar": "Calendar", "promise": "Promise", "watcher": "Watcher", "card": "Card", "chat": "Chat", "other": "Other",
    ]

    public static func source(_ card: Card) -> Chip {
        Chip(sourceNames[card.source.rawValue] ?? card.source.rawValue)
    }

    /// Needs you, Snoozed, Sending, Sent, Done, Dismissed or Send failed.
    public static func status(_ card: Card) -> Chip {
        switch card.status {
        case .known(.open): Chip("Needs you", .blue)
        case .known(.snoozed): Chip("Snoozed")
        case .known(.sending): Chip("Sending", .orange)
        case .known(.sent): Chip("Sent", .green)
        case .known(.done): Chip("Done", .green)
        case .known(.dismissed): Chip("Dismissed")
        case .known(.failed): Chip("Send failed", .red)
        case .unknown(let raw): Chip(raw)
        }
    }

    public static func project(_ card: Card) -> Chip? {
        guard let p = card.project, !p.name.isEmpty else { return nil }
        return Chip(p.name, url: p.url)
    }

    /// The chips on a list row, in the board's order. The project chip is left out when the list
    /// is already grouped by project.
    public static func row(_ card: Card, showProject: Bool) -> [Chip] {
        var chips = [source(card)]
        if showProject, let p = project(card) { chips.append(Chip(p.text)) }
        if card.draft != nil { chips.append(Chip("Draft ready", .blue)) }
        switch card.effort {
        case .known(.quick)?: chips.append(Chip("2 min"))
        case .known(.focus)?: chips.append(Chip("Focus"))
        default: break
        }
        if !(card.choices ?? []).isEmpty && BoardEvents.isOpen(card) { chips.append(Chip("Your call", .blue)) }
        if card.status == .known(.failed) { chips.append(Chip("Send failed", .red)) }
        return chips
    }

    /// "upd 5m ago" (short) or "Updated 5m ago" on every card with an updated time, also one unchanged since it was created.
    public static func updated(_ card: Card, short: Bool) -> RelativeTime? {
        guard let u = card.updated, TimeText.date(u) != nil else { return nil }
        return RelativeTime(short ? "upd " : "Updated ", u)
    }
}

/// Everything one card row in a list shows.
public struct CardRowInfo: Hashable, Sendable {
    public var id: String
    public var title: String
    public var chips: [Chip]
    public var reply: ReplyState?
    /// "until <time>" for a snoozed card, which shows no age.
    public var snoozedUntil: String?
    public var age: RelativeTime?
    public var updated: RelativeTime?

    public init(_ card: Card, showProject: Bool, replying: [String: Bool]) {
        id = card.id
        title = card.title
        chips = CardChips.row(card, showProject: showProject)
        reply = ReplyState(cardID: card.id, replying: replying)
        if card.status == .known(.snoozed) {
            snoozedUntil = "until " + TimeText.when(card.snoozeUntil)
        } else {
            age = RelativeTime("", card.created)
            updated = CardChips.updated(card, short: true)
        }
    }
}
