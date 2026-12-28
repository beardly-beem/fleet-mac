import FleetModel

/// Turns what is new on the board into notifications and the bell's list, and saves what is
/// unseen, so a relaunch announces nothing twice and keeps the list. The bell, the Dock badge
/// and the menu bar count all come from that one list, so they always agree.
@MainActor
final class Attention {
    struct Saved: Codable {
        var diff = BoardDiff()
        var unseen = Unseen()
    }

    private let store: BoardStore
    private let notifier: Notifier
    private let file: StateFile<Saved>
    private(set) var unseen: Unseen
    /// Called with the bell's count whenever it may have changed, for the Dock and menu bar badge.
    var onCount: (Int) -> Void = { _ in }
    /// Called with what needs the user after every fetch and every open, for the title bar bell.
    var onNeedsYou: ([Unseen.Entry]) -> Void = { _ in }
    /// What the user is looking at right now, if anything. New replies there count as seen.
    var showing: () -> BoardTarget? = { nil }
    /// What is in front of the user: the board window with the app active. A reply there is read as
    /// it lands, so it posts nothing.
    var inFront: () -> BoardTarget? = { nil }
    /// The notification kinds turned on in Settings.
    var allowed: (NoticeKind) -> Bool = { _ in true }

    /// The store must start from `file`'s saved diff (see `savedDiff`).
    init(store: BoardStore, notifier: Notifier, file: StateFile<Saved>) {
        self.store = store
        self.notifier = notifier
        self.file = file
        unseen = file.load()?.unseen ?? Unseen()
        store.onUpdate = { [weak self] in self?.handle($0) }
    }

    static func savedDiff(_ file: StateFile<Saved>) -> BoardDiff {
        file.load()?.diff ?? BoardDiff()
    }

    /// The user opened a card or the chat in the window.
    func opened(_ target: BoardTarget) {
        unseen.open(target)
        save()
    }

    private func handle(_ events: [BoardEvent]) {
        guard let board = store.board else { return }
        let front = inFront()
        for event in events where allowed(NoticeKind(event)) && !event.isRead(lookingAt: front) {
            if let notice = NoticeRules.notice(for: event, board: board, chat: store.chat) {
                notifier.post(notice)
            }
        }
        notifier.schedule(allowed(.meetingPrep) ? MeetingAlerts.upcoming(board: board, now: .now) : [])
        unseen.add(events)
        if let target = showing() { unseen.open(target) }
        unseen.keep(onlyCurrent: BoardEvents.current(board: board, chat: store.chat, now: .now), board: board)
        save()
    }

    /// The user marked one bell item read, or all of them (nil).
    func markRead(_ entry: Unseen.Entry?) {
        if let entry { unseen.markRead(entry, board: store.board) } else { unseen.markAllRead(board: store.board, chat: store.chat, now: .now) }
        save()
    }

    /// What needs the user now, newest first: the bell and the menu bar menu list this.
    func needsYou() -> [Unseen.Entry] {
        unseen.needsYou(board: store.board, chat: store.chat, now: .now)
    }

    /// Asks the badge to count again, after Settings changed what it counts.
    func recount() { onCount(needsYou().count) }

    private func save() {
        file.save(Saved(diff: store.diff, unseen: unseen))
        let entries = needsYou()
        onCount(entries.count)
        onNeedsYou(entries)
    }
}
