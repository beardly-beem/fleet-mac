extension Record where Fields == BoardSnapshotFields {
    /// The board with a send the server just confirmed already shown as sent, so the card turns
    /// Sent with the server's answer rather than a refetch later. The refetch that follows
    /// replaces it with what the server holds. Nil when there is nothing to show early.
    public func confirming(_ action: CardAction, on cardID: String, result: ActionResult) -> BoardSnapshot? {
        guard result.ok, case .send(let scope, _) = action, let i = self.cards.firstIndex(where: { $0.id == cardID }) else { return nil }
        var board = self
        switch scope {
        case .draft:
            board.cards[i].status = .known(.sent)
        case .all:
            board.cards[i].status = .known(.sent)
            for j in board.cards[i].drafts?.indices ?? 0..<0 { board.cards[i].drafts?[j].status = .known(.sent) }
        case .item(let j):
            guard board.cards[i].drafts?.indices.contains(j) == true else { return nil }
            board.cards[i].drafts?[j].status = .known(.sent)
        }
        return board
    }
}
