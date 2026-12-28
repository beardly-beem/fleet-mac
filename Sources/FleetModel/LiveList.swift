/// Keeps the user's place when the board changes under him. Rows keep the server's order (cards sort
/// by when the board first saw them, so a rewritten card does not move), and the selected row
/// stays in the list after it leaves the view, until the selection moves.
public enum LiveList {
    /// The sections to show after a refetch. When the selected row was shown before and is not
    /// in `current`, it is put back after the nearest row above it that is still there.
    /// `refreshed` replaces its old content, for a card still on the board in another state.
    public static func merge(previous: [BoardLists.Section], current: [BoardLists.Section],
                             selected: Selection?, refreshed: BoardLists.Row? = nil) -> [BoardLists.Section] {
        guard let selected else { return current }
        let now = current.flatMap(\.rows).compactMap(\.selection)
        guard !now.contains(selected) else { return current }
        let before = previous.flatMap(\.rows)
        guard let at = before.firstIndex(where: { $0.selection == selected }) else { return current }
        let row = refreshed ?? before[at]
        var sections = current.isEmpty ? [BoardLists.Section(title: previous.first?.title, rows: [])] : current
        let anchor = before[..<at].reversed().compactMap(\.selection).first(where: now.contains)
        for s in sections.indices {
            if let anchor, let i = sections[s].rows.firstIndex(where: { $0.selection == anchor }) {
                sections[s].rows.insert(row, at: i + 1)
                return sections
            }
        }
        sections[0].rows.insert(row, at: 0)
        return sections
    }
}
