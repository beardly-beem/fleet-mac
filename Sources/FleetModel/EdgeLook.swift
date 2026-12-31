/// What the line along the top of the focused pane shows for the card in it: the card's effort,
/// and whether something is being done on it right now.
public struct EdgeLook: Sendable, Equatable {
    public var effort: Effort?
    public var working: Bool

    public init(effort: Effort? = nil, working: Bool = false) {
        self.effort = effort
        self.working = working
    }

    /// No card, or a card with no effort and nothing running: the plain accent line.
    public static let plain = EdgeLook()

    /// Working while one of the user's actions on the card is in flight (a send, a save, a choice, a
    /// snooze), while the board is still sending it, and while a Tell panel note is on its way or
    /// the agent has it. A note the agent has not picked up yet (Queued) is waiting, not work.
    public init(card: Card, actionRunning: Bool, reply: ReplyState?) {
        if case .known(let effort) = card.effort { self.effort = effort } else { effort = nil }
        working = actionRunning || card.status == .known(.sending) || reply == .sending || reply == .chloeHasIt
    }
}
