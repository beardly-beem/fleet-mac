import Foundation

/// Which cards and items each view holds, the counts in the sidebar and the empty texts, by the
/// web board's rules.
public struct BoardLists: Sendable {
    public let board: BoardSnapshot
    public let now: Date
    public let chatUnread: Int
    public let projects: ProjectsState
    /// The Projects view's rows.
    public let projectRows: [ProjectRow]

    public let questItems: [QuestItem]
    /// Quest log items whose card is still open.
    public let questOpen: [QuestItem]
    public let quick: [Card]
    public let focus: [Card]
    /// Every open card: open, failed or sending.
    public let everything: [Card]
    public let snoozed: [Card]
    public let waiting: [WaitingItem]
    /// Sent, done or dismissed in the last 7 days, newest first.
    public let closed: [Card]
    private let byID: [String: Card]

    public static let closedWindow: TimeInterval = 7 * 86400

    public init(board: BoardSnapshot, now: Date, chatUnread: Int = 0, projects: ProjectsState = .unknown) {
        self.board = board
        self.now = now
        self.chatUnread = chatUnread
        self.projects = projects
        projectRows = projects.summary.map { ProjectRules.rows($0, now: now) } ?? []
        byID = Dictionary(board.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let open = board.cards.filter(BoardEvents.isOpen)
        questItems = board.attack?.items ?? []
        let ids = byID
        questOpen = questItems.filter { $0.card.flatMap { ids[$0] }.map(BoardEvents.isOpen) ?? false }
        quick = open.filter { $0.effort == .known(.quick) }
        focus = open.filter { $0.effort == .known(.focus) }
        everything = open
        snoozed = board.cards.filter { $0.status == .known(.snoozed) }
        waiting = board.attack?.waiting ?? []
        closed = board.cards
            .filter { Self.isClosed($0) && TimeText.date($0.closedAt).map { now.timeIntervalSince($0) < Self.closedWindow } ?? false }
            .sorted { ($0.closedAt ?? "") > ($1.closedAt ?? "") }
    }

    public static func isClosed(_ card: Card) -> Bool {
        card.status.known.map { [.sent, .done, .dismissed].contains($0) } ?? false
    }

    public func card(_ id: String?) -> Card? {
        id.flatMap { byID[$0] }
    }

    /// "3 need you", "1 needs you" or "All clear".
    public var needsYou: String {
        let n = everything.count
        return n == 0 ? "All clear" : "\(n) need\(n == 1 ? "s" : "") you"
    }

    /// "(3) the agent's board", or the plain title when nothing needs the user.
    public var windowTitle: String {
        everything.isEmpty ? "\(AgentName.current)'s board" : "(\(everything.count)) \(AgentName.midSentence)'s board"
    }

    /// The view to show when none is remembered.
    public var defaultView: BoardView { questOpen.isEmpty ? .everything : .quest }

    public func isLate(_ w: WaitingItem) -> Bool {
        TimeText.date(w.expect).map { $0 < now } ?? false
    }

    // MARK: Sidebar

    public struct NavEntry: Hashable, Sendable {
        public enum Tone: Sendable, Hashable { case late, new }
        public var view: BoardView
        /// What the view holds, in words: the row's tooltip.
        public var subtitle: String
        /// The number in the row's badge. Nil shows no badge.
        public var count: Int?
        /// A tile with nothing left turns into a Done tile.
        public var done: Bool
        public var tone: Tone?
    }

    public var nav: [NavEntry] {
        let late = waiting.filter(isLate).count
        func tile(_ v: BoardView, _ sub: String, _ n: Int) -> NavEntry {
            let doneSub = v == .quest ? "Quest log complete. Nice work." : "All done for now"
            return NavEntry(view: v, subtitle: n == 0 ? doneSub : sub, count: n, done: n == 0)
        }
        return [
            tile(.quest, "Needs you now, ranked by \(AgentName.midSentence)", questOpen.count),
            tile(.quick, "Small things, a few minutes each", quick.count),
            tile(.focus, "Big things that need a block of time", focus.count),
            NavEntry(view: .everything, subtitle: "\(everything.count) open", count: everything.count, done: false),
            NavEntry(view: .snoozed, subtitle: "\(snoozed.count) parked", count: snoozed.count, done: false),
            NavEntry(view: .waiting, subtitle: "\(waiting.count) waiting" + (late > 0 ? " · \(late) late" : ""),
                     count: waiting.count, done: false, tone: late > 0 ? .late : nil),
            NavEntry(view: .closed, subtitle: "\(closed.count) closed", count: closed.count, done: false),
            NavEntry(view: .chat, subtitle: chatUnread > 0 ? "\(chatUnread) new from \(AgentName.midSentence)" : "Anything, no card needed",
                     count: chatUnread > 0 ? chatUnread : nil, done: false, tone: chatUnread > 0 ? .new : nil),
            NavEntry(view: .projects, subtitle: projectsSubtitle, count: projectCount, done: false),
        ]
    }

    private var projectsSubtitle: String {
        switch projects {
        case .unknown: "Loading"
        case .missing: "Not on this board"
        case .loaded: "\(projectCount ?? 0) open"
        }
    }

    /// Open projects, once the board has sent them.
    private var projectCount: Int? {
        guard case .loaded = projects else { return nil }
        return projectRows.filter { $0.key != ProjectRules.otherKey }.count
    }

    // MARK: Lists

    public struct QuestRow: Hashable, Sendable {
        /// Nil once the card is closed: the row shows a check.
        public var number: Int?
        public var title: String
        public var why: String?
        public var when: String?
        public var cardID: String?
        /// False when the card is gone, so the row cannot open anything.
        public var enabled: Bool
        public var cleared: Bool { number == nil }
    }

    public struct WaitingRow: Hashable, Sendable {
        public var key: WaitingKey
        public var title: String
        /// "waiting since today" or "waiting 4d".
        public var since: String?
        /// "Due Dec 9", or "Overdue" in orange.
        public var due: Chip?
        public var noContext: Bool
    }

    public enum Row: Hashable, Sendable {
        case quest(QuestRow)
        case card(CardRowInfo)
        case waiting(WaitingRow)
        case project(ProjectRow)

        /// What clicking the row selects, if anything.
        public var selection: Selection? {
            switch self {
            case .quest(let q): q.enabled ? q.cardID.map(Selection.card) : nil
            case .card(let c): .card(c.id)
            case .waiting(let w): .waiting(w.key)
            case .project(let p): .project(p.key)
            }
        }
    }

    public struct Section: Hashable, Sendable {
        /// A project or a person. Nil for an ungrouped list.
        public var title: String?
        public var count: Int?
        public var rows: [Row]
    }

    /// The list a view shows, grouped as the board groups it.
    public func sections(_ view: BoardView) -> [Section] {
        switch view {
        case .quest:
            let rows = questItems.enumerated().map { i, q -> Row in
                let c = card(q.card)
                let open = c.map(BoardEvents.isOpen) ?? false
                return .quest(QuestRow(number: open ? i + 1 : nil, title: q.title, why: q.why, when: q.when,
                                       cardID: q.card, enabled: c != nil))
            }
            return rows.isEmpty ? [] : [Section(rows: rows)]
        case .chat:
            return []
        case .projects:
            return projectRows.isEmpty ? [] : [Section(rows: projectRows.map(Row.project))]
        case .waiting:
            var people: [String] = []
            for w in waiting where !people.contains(w.person) { people.append(w.person) }
            return people.map { p in
                Section(title: p, rows: waiting.filter { $0.person == p }.map { .waiting(waitingRow($0)) })
            }
        default:
            let cards = self.cards(view)
            let name = { (c: Card) in c.project?.name ?? "" }
            guard view == .everything, cards.contains(where: { !name($0).isEmpty }) else {
                return cards.isEmpty ? [] : [Section(rows: cards.map { cardRow($0, showProject: true) })]
            }
            // Projects first, by name, then cards with no project under "Other". The sort is stable.
            let sorted = cards.enumerated().sorted { a, b in
                let (pa, pb) = (name(a.element), name(b.element))
                if pa.isEmpty != pb.isEmpty { return !pa.isEmpty }
                if pa != pb { return pa.localizedCompare(pb) == .orderedAscending }
                return a.offset < b.offset
            }.map(\.element)
            var sections: [Section] = []
            for c in sorted {
                let title = name(c).isEmpty ? "Other" : name(c)
                if sections.last?.title != title { sections.append(Section(title: title, count: 0, rows: [])) }
                sections[sections.count - 1].rows.append(cardRow(c, showProject: false))
                sections[sections.count - 1].count! += 1
            }
            return sections
        }
    }

    /// The cards a card view holds, in its order.
    private func cards(_ view: BoardView) -> [Card] {
        switch view {
        case .quick: quick
        case .focus: focus
        case .everything: everything
        case .snoozed: snoozed
        case .closed: closed
        case .quest: questOpen.compactMap { card($0.card) }
        case .waiting, .chat, .projects: []
        }
    }

    /// The selections a view's rows lead to, top to bottom: the path the arrow keys walk.
    private func selections(_ view: BoardView) -> [Selection] {
        view == .chat ? [.chat] : sections(view).flatMap(\.rows).compactMap(\.selection)
    }

    /// What a view selects when the user switches to it.
    public func firstSelection(_ view: BoardView) -> Selection? {
        switch view {
        case .quest: questOpen.first?.card.map(Selection.card)
        case .chat: .chat
        default: selections(view).first
        }
    }

    /// The line above the Quest log.
    public var headline: String? { board.attack?.headline }

    /// The text a view shows when it has nothing, or a closing note (a cleared Quest log).
    public func note(_ view: BoardView) -> String? {
        switch view {
        case .quest:
            if questItems.isEmpty { return "No quest log yet. It arrives with the 8am digest." }
            return questOpen.isEmpty ? "Quest log cleared. Zoe is very proud of you." : nil
        case .chat:
            // The web board explains the chat here. The app leaves it out (the user, 2026-12-07).
            return nil
        case .waiting:
            return waiting.isEmpty ? "Nobody owes you anything right now." : nil
        case .quick: return quick.isEmpty ? "No quick cards right now." : nil
        case .focus: return focus.isEmpty ? "No focus cards right now." : nil
        case .everything: return everything.isEmpty ? "Nothing needs you right now. Zoe is napping on the keyboard." : nil
        case .snoozed: return snoozed.isEmpty ? "Nothing snoozed." : nil
        case .closed: return closed.isEmpty ? "Nothing closed yet today." : nil
        case .projects:
            switch projects {
            case .unknown: return "Loading projects."
            case .missing: return "This board has no project summary yet. It comes with the projects patch."
            case .loaded(let s): return projectRows.isEmpty ? "No open projects." : ProjectRules.staleNote(s.linear)
            }
        }
    }

    /// The view a card lives in when a link opens it: the board's own rule.
    public static func home(of card: Card?) -> BoardView {
        guard let card else { return .everything }
        if card.status == .known(.snoozed) { return .snoozed }
        return isClosed(card) ? .closed : .everything
    }

    /// A project's detail, or nil when it left the summary.
    public func projectDetail(_ key: String) -> ProjectDetail? {
        guard let s = projects.summary, let p = ProjectRules.project(key, in: s) else { return nil }
        return ProjectDetail(p, freshness: s.linear, now: now)
    }

    public func waitingItem(_ key: WaitingKey) -> WaitingItem? {
        waiting.first { WaitingKey($0) == key }
    }

    private func cardRow(_ c: Card, showProject: Bool) -> Row {
        .card(CardRowInfo(c, showProject: showProject, replying: board.replying))
    }

    private func waitingRow(_ w: WaitingItem) -> WaitingRow {
        let days = TimeText.daysSince(w.since, now: now)
        let late = isLate(w)
        return WaitingRow(
            key: WaitingKey(w), title: w.what,
            since: days.map { $0 == 0 ? "waiting since today" : "waiting \($0)d" },
            due: w.expect.map { _ in late ? Chip("Overdue", .orange) : Chip("Due " + TimeText.shortDate(w.expect)) },
            noContext: (w.context ?? "").isEmpty)
    }
}
