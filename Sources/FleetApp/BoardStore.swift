import FleetAPI
import FleetModel
import Foundation

/// The latest board the app has seen, and what is new in it.
@MainActor
final class BoardStore {
    private(set) var board: BoardSnapshot?
    private(set) var chat: [ChatMessage] = []
    private(set) var diff: BoardDiff
    /// After every fetch that reached the server, with the events that are new since the last one.
    var onUpdate: ([BoardEvent]) -> Void = { _ in }
    /// After every fetch, reached or not, before `onUpdate`. The native board follows this.
    var onFetch: (BoardFeed.Update) -> Void = { _ in }
    private var task: Task<Void, Never>?

    init(diff: BoardDiff = BoardDiff()) {
        self.diff = diff
    }

    func start(feed: BoardFeed) {
        task = Task {
            for await update in await feed.updates() {
                apply(update)
            }
        }
    }

    func stop() {
        task?.cancel()
    }

    func apply(_ update: BoardFeed.Update) {
        onFetch(update)
        guard case .board(let board, let chat, _) = update else { return }
        self.board = board
        self.chat = chat.messages
        let events = BoardEvents.current(board: board, chat: chat.messages, now: Date())
        onUpdate(diff.absorb(events, cardsOnBoard: Set(board.cards.map(\.id))))
    }
}
