/// What is new on the board since the last look. It remembers the key of every event it has
/// passed on, so a refetch or a relaunch (when saved) never passes one on twice.
public struct BoardDiff: Codable, Equatable, Sendable {
    /// Event key to the card it is about ("" for none).
    private var known: [String: String] = [:]
    private var primed = false

    public init() {}

    /// Returns the events not passed on before. The first call only records what is there,
    /// so what was on the board before the app first ran is not announced.
    ///
    /// Keys of events that no longer hold are forgotten, except those of cards still on the
    /// board: a snoozed card that comes back is not new again.
    public mutating func absorb(_ events: [BoardEvent], cardsOnBoard: Set<String>) -> [BoardEvent] {
        let fresh = primed ? events.filter { known[$0.key] == nil } : []
        let current = Set(events.map(\.key))
        known = known.filter { current.contains($0.key) || cardsOnBoard.contains($0.value) }
        for event in events { known[event.key] = event.card ?? "" }
        primed = true
        return fresh
    }
}
