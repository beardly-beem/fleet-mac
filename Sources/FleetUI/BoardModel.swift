import FleetModel
import Foundation
import Observation
import SwiftUI

/// The native board's state: the latest board, the view and selection, which pane has the
/// keyboard, and the detail being read. The rules live in FleetModel. Side effects go out
/// through the callbacks, so the views never talk to the server.
@MainActor
@Observable
public final class BoardModel {
    public enum Pane: CaseIterable, Sendable { case list, detail, inspector }

    public enum Detail: Equatable {
        case none
        case card(CardDetail)
        case waiting(WaitingDetail)
        case chat([Message])
        case project(ProjectDetail)
        /// The selected card or item left the board.
        case gone
    }

    public private(set) var lists: BoardLists?
    public private(set) var chat: [ChatMessage] = []
    public private(set) var connection: Connection = .connecting
    public private(set) var view: BoardView
    public private(set) var selection: Selection?
    public private(set) var focus: Pane = .list
    /// The list as shown: the view's sections, plus the selected row if it just left the view.
    public private(set) var sections: [BoardLists.Section] = []
    public private(set) var detail: Detail = .none
    public var showInspector = true {
        didSet { if showInspector != oldValue, !echoing { inspectorWanted = (showInspector, .now) } }
    }
    @ObservationIgnored private var inspectorWanted = (shown: true, at: Date.distantPast)
    @ObservationIgnored private var echoing = false

    /// The inspector's own write to its shown state, as when the user drags it shut. While it
    /// slides after the app moved it (Cmd+R), SwiftUI writes back the state it had before,
    /// which closed a panel Cmd+R had just opened and reopened one it had just closed, so one
    /// Cmd+R seemed to need two. Such an echo, within 0.6 s of the app's move, is taken so
    /// SwiftUI and the model agree, then the app's state is put back on the next turn.
    public func inspectorPresented(_ shown: Bool) {
        let wanted = inspectorWanted
        // The box that had the keyboard, or was about to, loses it while the echo hides the
        // panel, and takes it again when the panel comes back.
        let box = focusedComposer.flatMap { $0 == .chat ? nil : $0 } ?? composerFocusRequest?.conversation
        echoing = true
        showInspector = shown
        echoing = false
        guard shown != wanted.shown, Date.now.timeIntervalSince(wanted.at) < 0.6 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.showInspector != wanted.shown else { return }
            self.showInspector = wanted.shown
            if wanted.shown, let box { self.focusComposer(box) }
        }
    }
    /// The sidebar folded to a rail of icons, as a web app's side nav. The toolbar
    /// button and Ctrl+Cmd+S fold and unfold it. It is never hidden.
    public var sidebarRail = false
    /// A card's Activity is unfolded. Folded at launch and never saved, so it holds for one session
    /// and every card.
    public var activityOpen = false
    /// The window is too narrow for the full sidebar, the list, a readable card and the Tell panel
    /// side by side. Set by the root view from the window's width.
    public var windowNarrow = false
    /// The sidebar shows as a rail: folded by the user, or while the Tell panel is turned on in a narrow
    /// window. It unfolds by itself when the user closes the Tell panel or the window widens. It stays a
    /// rail on the views that have no Tell panel (the chat, a project), so going from a card to
    /// the chat and back does not fold and unfold it, which cost 40 ms each way.
    public var railShown: Bool { sidebarRail || (windowNarrow && showInspector) }
    /// True while Command is held for a moment: the sidebar shows each view's key.
    public var showingKeyHints = false
    /// The Tell panel's width on screen, 0 when it is closed, so the title bar's status pill can stay
    /// left of it. The app reads it from the window's split view after each layout, so it moves
    /// through the panel's slide.
    public var inspectorWidth: CGFloat = 0
    /// The width the Tell panel opens at: the last one the user dragged it to.
    public var tellChloeWidth: CGFloat = TellChloeWidth.standard
    public var onTellChloeWidth: (CGFloat) -> Void = { _ in }

    /// The user dragged the Tell panel's left edge: the panel opens at this width next time, and after
    /// a relaunch. The app calls this only for their drag, never for a width the layout passes
    /// through (a narrow window, the panel sliding in).
    public func tellChloeDragged(to width: CGFloat) {
        let width = min(max(width, TellChloeWidth.range.lowerBound), TellChloeWidth.range.upperBound)
        guard abs(width - tellChloeWidth) >= 1 else { return }
        tellChloeWidth = width
        onTellChloeWidth(width)
    }
    /// The detail's scroll position, which the arrow keys move while the detail has the keyboard.
    public var detailScroll = ScrollPosition(edge: .top)
    public var detailOffset: CGFloat = 0
    /// The detail's top inset (under the toolbar). `scrollTo(y:)` counts from above it, the offset from below.
    public var detailInset: CGFloat = 0
    /// Card actions, draft edits and the boxes to the agent.
    public let actions = ActionsModel()
    /// The draft box the user is typing in, so Cmd+Return and Cmd+S act on that item.
    public var focusedDraft: DraftField?
    /// The box to the agent the user is typing in, so Cmd+Return sends it.
    public var focusedComposer: Conversation?
    /// Asks a box to the agent to take the keyboard. The number changes with each ask.
    public private(set) var composerFocusRequest: (conversation: Conversation, serial: Int)?
    /// The snooze picker is open: 1 to 5 pick a time.
    public var snoozePicking = false
    /// The time picker of "Pick a time" is open, with the time it shows.
    public var pickingTime = false
    public var snoozeTime = Date()
    /// The item of a project's detail the arrow keys are on, while the detail has the keyboard.
    public private(set) var projectItem: Int?
    private var projects: ProjectsState = .unknown
    /// The search palette, while it is open.
    public private(set) var search: SearchPalette?
    /// The sheet of every shortcut is open.
    public var showingHelp = false
    /// What needs the user, newest first, as the title bar bell and the menu bar menu list it.
    public var needsYou: [Unseen.Entry] = []
    /// Marks one bell item read, or all of them (nil). The app saves it and sends a new list.
    public var onMarkRead: (Unseen.Entry?) -> Void = { _ in }
    /// Banners for meetings whose prep alert is due, soonest first, across the top of the window.
    public var prepBanners: [PrepMeeting] = []
    /// The bell's list is open.
    public var showingBell = false
    private var chatSeen: String?
    private var viewChosen: Bool
    private let now: () -> Date

    /// The view changed: the app remembers it between launches.
    public var onView: (BoardView) -> Void = { _ in }
    /// A card or the chat was opened, for the unseen count.
    public var onOpen: (BoardTarget) -> Void = { _ in }
    /// The newest chat reply the user has seen, to remember between launches.
    public var onChatSeen: (String) -> Void = { _ in }
    /// View, Snooze or Dismiss on a prep banner.
    public var onPrepBanner: (PrepBannerAction, PrepMeeting) -> Void = { _, _ in }
    /// Opens the board page in the default browser, the page the phone uses.
    public var onOpenInBrowser: () -> Void = {}
    /// Opens a link that leaves the board, in the default browser.
    public var onOpenURL: (String) -> Void = { _ in }
    public var onCopy: (String) -> Void = { _ in }
    /// Asks the server for the latest board and chat in the background. The cached ones show meanwhile.
    /// The user zoomed the text to this `TextSize` step. The app saves it and applies it to `TextScale`.
    public var onTextSize: (Int) -> Void = { TextScale.shared.step = $0 }
    public var onRefresh: () -> Void = {}
    /// Asks for files to attach to a conversation (the system open panel in the app).
    public var onAttach: (Conversation) -> Void = { _ in }

    public init(view: BoardView?, chatSeen: String?, now: @escaping () -> Date = Date.init) {
        self.view = view ?? .quest
        viewChosen = view != nil
        self.chatSeen = chatSeen
        self.now = now
        actions.onConfirmed = { [weak self] action, cardID, result in
            guard let self, let lists, let board = lists.board.confirming(action, on: cardID, result: result) else { return }
            apply(board: board, chat: chat)
        }
    }

    // MARK: Board updates

    /// A new board from the server. The view, the selection and the list order stay put.
    /// `projects` nil keeps the projects the user already has.
    /// Records the last fetch left out because they could not be read, in words.
    public private(set) var skipped: [String] = []

    public func apply(board: BoardSnapshot, chat: [ChatMessage], projects: ProjectsState? = nil, chatSkipped: [String] = []) {
        skipped = board.skipped + chatSkipped
        self.chat = ChatHistory.merge(self.chat, chat)
        if let projects { self.projects = projects }
        connection = .live
        if chatSeen == nil || selection == .chat { markChatSeen() }
        let lists = BoardLists(board: board, now: now(), chatUnread: ChatUnread.count(self.chat, lastSeen: chatSeen), projects: self.projects)
        self.lists = lists
        actions.absorb(board)
        if !viewChosen {
            view = lists.defaultView
            viewChosen = true
        }
        if selection == nil { selection = lists.firstSelection(view); announce() }
        refreshSections(keepingFrom: sections)
        refreshDetail()
        refreshSearch()
    }

    public func unreachable() {
        connection = .unreachable
    }

    /// The server answered with something the app cannot read. The last board stays on screen.
    public func unreadable(_ reason: String) {
        connection = .unreadable(reason)
    }

    // MARK: Moving around

    /// Back and Forward. Every view change and every item opened is a visit, a move between
    /// cards in the same list included.
    public private(set) var history = NavHistory<NavPlace>()

    /// Where the user is now, for the history.
    public var place: NavPlace {
        NavPlace(view: view, selection: selection, scroll: Double(detailOffset), tellChloe: showInspector)
    }

    /// Runs a move and records it as a visit when it changed the view or the selection.
    private func visit(_ move: () -> Void) {
        let from = place
        move()
        if from.view != view || from.selection != selection { history.visit(from: from, to: place) }
    }

    /// Goes back to a place as it was left: its view, item, scroll and the Tell panel.
    private func restore(_ p: NavPlace) {
        if view != p.view { view = p.view; onView(p.view) }
        setSelection(p.selection)
        showInspector = p.tellChloe
        restoreScroll(to: CGFloat(p.scroll))
    }

    /// The detail's content height, which grows as a card's sections lay out.
    public var detailHeight: CGFloat = 0
    private var scrollRestore: Task<Void, Never>?

    /// Scrolls the new detail back to `y` once its content has stopped growing. SwiftUI
    /// drops a target set while the content is still laying out, and skips one it has
    /// already applied, so each try asks for a slightly different one. Gives up after 2 s.
    private func restoreScroll(to y: CGFloat) {
        scrollRestore?.cancel()
        scrollRestore = Task { @MainActor [weak self] in
            var lastHeight: CGFloat = -1
            for attempt in 1...20 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                if abs(self.detailOffset - y) < 2 { return }
                if self.detailHeight == lastHeight {
                    self.detailScroll.scrollTo(y: y + self.detailInset + CGFloat(attempt) * 0.01)
                }
                lastHeight = self.detailHeight
            }
        }
    }

    public func goBack() -> Bool {
        guard let p = history.back(from: place) else { return false }
        restore(p)
        return true
    }

    public func goForward() -> Bool {
        guard let p = history.forward(from: place) else { return false }
        restore(p)
        return true
    }

    /// Switches view and selects its first item, as the board's number keys do.
    public func show(_ view: BoardView) {
        visit {
            self.view = view
            onView(view)
            setSelection(lists?.firstSelection(view))
        }
    }

    /// Opens an item in the current view, as a visit.
    public func select(_ selection: Selection?) {
        visit { setSelection(selection) }
    }

    private func setSelection(_ selection: Selection?) {
        let changed = selection != self.selection
        self.selection = selection
        if changed {
            detailScroll = ScrollPosition(edge: .top)
            // The new detail starts at the top. The offset says so at once, before the scroll
            // view reports it, so the history records the right place.
            detailOffset = -detailInset
            snoozePicking = false
            pickingTime = false
            focusedDraft = nil
            projectItem = nil
        }
        if selection == .chat { markChatSeen() }
        refreshSections(keepingFrom: [])
        refreshDetail()
        if changed { announce() }
    }

    /// A link in card text, a related-card button or a notification: opens a card in the view it lives in.
    public func open(card id: String) {
        visit {
            let home = BoardLists.home(of: lists?.card(id))
            if view != home { view = home; onView(home) }
            setSelection(.card(id))
        }
        focus = .detail
    }

    public func openChat() {
        visit {
            if view != .chat { view = .chat; onView(.chat) }
            setSelection(.chat)
        }
        onRefresh()
    }

    /// Opens an item from the bell, its card or the chat, and marks it read as its check does.
    /// A stale watcher has nothing to open and leaves the board as it is.
    public func open(_ entry: Unseen.Entry) {
        showingBell = false
        onMarkRead(entry)
        switch entry.target {
        case .card(let id): open(card: id)
        case .chat: openChat()
        case nil: break
        }
    }

    /// Runs one board command. Returns false when it does not apply right now.
    @discardableResult
    public func perform(_ command: BoardCommand) -> Bool {
        switch command {
        case .show(let v): show(v)
        case .nextItem, .previousItem:
            let step = command == .nextItem ? 1 : -1
            // The board owns the arrows: at either end of the list a press stays here, so the
            // list view never moves its own selection behind the board's back.
            if focus == .list { _ = move(step); return true }
            if let d = projectDetail { moveProjectItem(step, in: d); return true }
            scrollDetail(step)
        // The arrows always stay with the board, so at either end of the list the list view
        // never moves its own selection, and the detail never scrolls on a card key.
        case .nextCard: _ = move(1)
        case .previousCard: _ = move(-1)
        case .focusDetail where pickingTime:
            snoozeAtPickedTime()
        case .focusList where search != nil:
            closeSearch()
        case .focusList where showingHelp:
            showingHelp = false
        case .showHelp:
            showingHelp.toggle()
        case .focusList where pickingTime || snoozePicking:
            pickingTime = false
            snoozePicking = false
        case .focusList where focus == .inspector && inspectorAvailable:
            hideTellChloe()
        case .focusDetail where focus == .detail:
            // In a project's detail Return opens the item the arrows are on, or starts on the first.
            guard let d = projectDetail, !d.items.isEmpty else { return false }
            guard let i = projectItem, d.items.indices.contains(i) else { projectItem = 0; return true }
            guard let target = d.items[i].target else { return false }
            openProjectItem(target)
        case .focusDetail:
            guard selection != nil else { return false }
            focus = .detail
            if let d = projectDetail, projectItem == nil, !d.items.isEmpty { projectItem = 0 }
        case .openSource where projectDetail != nil:
            guard let url = projectDetail?.url else { return false }
            onOpenURL(url)
        case .focusList: focus = .list
        case .nextPane, .previousPane:
            let panes = Pane.allCases.filter { $0 != .inspector || inspectorAvailable }
            let i = panes.firstIndex(of: focus) ?? 0
            focus = panes[(i + (command == .nextPane ? 1 : panes.count - 1)) % panes.count]
        case .openInBrowser: onOpenInBrowser()
        case .openChat:
            closeSearch()
            openChat()
            focusComposer(.chat)
        case .search:
            if search == nil { openSearch() } else { closeSearch() }
        case .toggleSidebar: sidebarRail.toggle()
        case .textBigger, .textSmaller, .textDefault:
            let now = TextScale.shared.step
            let next = command == .textDefault ? 0 : TextSize.clamp(now + (command == .textBigger ? 1 : -1))
            guard next != now else { return false }
            onTextSize(next)
        case .back: return goBack()
        case .forward: return goForward()
        default:
            return performCardCommand(command)
        }
        return true
    }

    /// Where an item of a project's detail leads: a card or waiting item opens in the app,
    /// a Linear page in the browser.
    public func openProjectItem(_ target: ProjectDetail.Target) {
        switch target {
        case .card(let id): open(card: id)
        case .waiting(let key):
            visit {
                if view != .waiting { view = .waiting; onView(.waiting) }
                setSelection(.waiting(key))
            }
            focus = .detail
        case .url(let url): onOpenURL(url)
        }
    }

    private var projectDetail: ProjectDetail? {
        if case .project(let d) = detail { d } else { nil }
    }

    /// Moves to the next or previous item, staying put at either end.
    private func moveProjectItem(_ step: Int, in d: ProjectDetail) {
        let next = projectItem.map { $0 + step } ?? (step > 0 ? 0 : d.items.count - 1)
        if d.items.indices.contains(next) { projectItem = next }
    }

    // MARK: Search

    public func openSearch() {
        search = SearchPalette()
        refreshSearch()
    }

    public func closeSearch() { search = nil }

    public func setSearchQuery(_ query: String) {
        guard search != nil, search?.query != query else { return }
        search?.query = query
        search?.index = 0
        refreshSearch()
    }

    /// Up and Down in the palette, wrapping round as the page's does.
    public func moveSearch(_ step: Int) {
        guard let s = search, !s.flat.isEmpty else { return }
        search?.index = (s.index + step + s.flat.count) % s.flat.count
    }

    /// Opens a result in its view and closes the palette.
    public func openSearchResult(_ i: Int? = nil) {
        guard let s = search, let lists else { return }
        let i = i ?? s.index
        guard s.flat.indices.contains(i) else { return }
        let result = s.flat[i]
        closeSearch()
        let target = Search.view(for: result, lists: lists)
        visit {
            if view != target { view = target; onView(target) }
            setSelection(result.target)
        }
    }

    private func refreshSearch() {
        guard let board = lists?.board, var palette = search else { return }
        palette.groups = Search.run(palette.terms, board: board).map { SearchPalette.Group(group: $0.group, results: $0.results) }
        palette.index = min(palette.index, max(0, palette.flat.count - 1))
        search = palette
    }

    /// The card on screen, as the server serves it.
    public var currentCard: Card? {
        selection?.cardID.flatMap { lists?.card($0) }
    }

    /// The line along the top of the focused pane: the open card's effort, and whether something
    /// is being done on it. Anything but a card on the board gets the plain line.
    public var edgeLook: EdgeLook {
        guard case .card(let d) = detail, let lists, let card = lists.card(d.id) else { return .plain }
        let reply = actions.replyState(d.conversation, for: .card(d.id), board: ReplyState(cardID: d.id, replying: lists.board.replying))
        return EdgeLook(card: card, actionRunning: actions.inFlight.busy(d.id), reply: reply)
    }

    /// Where the Tell panel writes for the selection, and the card its notes travel on.
    public var conversation: (Conversation, cardID: String?)? {
        switch detail {
        case .card(let d): (.card(d.id), d.id)
        case .waiting(let w): (.waiting(w.key), w.relatedCard?.selection.cardID)
        case .chat: (.chat, nil)
        case .project, .none, .gone: nil
        }
    }

    /// Pick a time: opens the time picker an hour from now.
    public func openTimePicker() {
        snoozePicking = false
        snoozeTime = now().addingTimeInterval(3600)
        pickingTime = true
    }

    public func snoozeAtPickedTime() {
        guard let card = currentCard else { return }
        pickingTime = false
        let until = snoozeTime
        Task { await actions.run(.snooze(until: until), on: card.id) }
    }

    /// Hides the Tell panel. The detail takes the keyboard if the panel had it.
    public func hideTellChloe() {
        showInspector = false
        if focus == .inspector { focus = .detail }
    }

    /// Esc in a text box: the box gives up the keyboard (the window does that) and its text
    /// stays. Leaving a Tell panel box puts the keyboard on the panel, so the next Esc hides it.
    public func leaveTextBox() {
        if let c = focusedComposer, c != .chat, inspectorAvailable { focus = .inspector }
        focusedComposer = nil
        focusedDraft = nil
    }

    public func focusComposer(_ c: Conversation) {
        if c != .chat { showInspector = true }
        composerFocusRequest = (c, (composerFocusRequest?.serial ?? 0) + 1)
    }

    /// The box asked for has the keyboard, so the ask is done and a later box does not take it again.
    public func composerTookFocus(_ c: Conversation) {
        if composerFocusRequest?.conversation == c { composerFocusRequest = nil }
    }

    /// Sends the box the user is typing in, or the selection's box.
    public func sendComposer() async {
        guard let (c, cardID) = conversation else { return }
        await actions.sendMessage(focusedComposer ?? c, toCard: focusedComposer == .chat ? nil : cardID)
    }

    /// Runs a choice at once, from the mouse or the keyboard. One that goes out asks for Touch ID,
    /// which is its only confirm.
    public func choose(_ choice: String) {
        guard let card = currentCard else { return }
        Task { await actions.run(.choose(choice), on: card.id) }
    }

    /// What a box's Stop button stands for right now, or nil when it shows Send.
    public func stopTarget(_ c: Conversation, cardID: String?) -> StopTarget? {
        StopTarget.target(c, cardID: cardID, chat: chat, replying: lists?.board.replying ?? [:])
    }

    private func performCardCommand(_ command: BoardCommand) -> Bool {
        if command == .stop {
            guard let (c, cardID) = conversation, let target = stopTarget(c, cardID: cardID) else { return false }
            Task { await actions.stop(c, target) }
            return true
        }
        if command == .send, focusedComposer != nil {
            Task { await sendComposer() }
            return true
        }
        if command == .replyToChloe || command == .attachFiles {
            guard let (c, _) = conversation else { return false }
            if command == .attachFiles { onAttach(focusedComposer ?? c); return true }
            // Cmd+R again, with the keyboard already in the panel's box, closes the panel.
            if c != .chat, showInspector, focusedComposer == c {
                // The box leaves the window with the panel, and so gives up the keyboard.
                leaveTextBox()
                hideTellChloe()
            } else {
                focusComposer(c)
            }
            return true
        }
        guard let card = currentCard, case .card(let d) = detail else { return false }
        let open = !d.closed
        let item = d.drafts?.items.first { $0.field == focusedDraft } ?? (d.drafts?.items.count == 1 ? d.drafts?.items.first : nil)
        switch command {
        case .send:
            guard let item, item.canSend else { return false }
            Task { await actions.send(card, item.index.map(SendScope.item) ?? .draft) }
        case .sendAll:
            guard d.drafts?.sendAll != nil else { return false }
            Task { await actions.send(card, .all) }
        case .save:
            guard let item, item.editable, actions.isDirty(item.field, on: card.id) else { return false }
            Task { await actions.save(card, index: item.index) }
        case .copyDraft:
            guard let item else { return false }
            onCopy(actions.value(item.field, on: card))
        case .choose(let n):
            guard case .open(let choices) = d.decision, choices.indices.contains(n - 1) else { return false }
            choose(choices[n - 1])
        case .done, .dismiss:
            guard open else { return false }
            Task { await actions.run(command == .done ? .done : .dismiss, on: card.id) }
        case .reopen:
            guard !open else { return false }
            Task { await actions.run(.reopen, on: card.id) }
        case .snooze:
            guard open else { return false }
            snoozePicking.toggle()
            pickingTime = false
        case .snoozePick(let n):
            guard open, snoozePicking else { return false }
            snoozePicking = false
            let presets = Snooze.presets(now: now())
            if presets.indices.contains(n - 1) {
                Task { await actions.run(.snooze(until: presets[n - 1].until), on: card.id) }
            } else {
                openTimePicker()
            }
        case .openSource:
            guard let url = d.meta.sourceURL else { return false }
            onOpenURL(url)
        case .openProject:
            guard let url = d.meta.project?.url else { return false }
            onOpenURL(url)
        default:
            return false
        }
        return true
    }

    /// The selections the list's rows lead to, top to bottom.
    public var rowSelections: [Selection] {
        view == .chat ? [.chat] : sections.flatMap(\.rows).compactMap(\.selection)
    }

    /// Whether there is a Tell panel log to show beside the detail.
    public var inspectorAvailable: Bool {
        guard showInspector else { return false }
        switch selection {
        case .card, .waiting: return true
        case .chat, .project, nil: return false
        }
    }

    public var chatUnread: Int { lists?.chatUnread ?? 0 }

    /// The cards on the board, whose ids become links in text.
    public var cardIDs: Set<String> { Set(lists?.board.cards.map(\.id) ?? []) }

    private func move(_ step: Int) -> Bool {
        let rows = rowSelections
        guard !rows.isEmpty else { return false }
        guard let current = selection, let i = rows.firstIndex(of: current) else {
            select(step > 0 ? rows.first : rows.last)
            return true
        }
        let next = i + step
        guard rows.indices.contains(next) else { return false }
        select(rows[next])
        return true
    }

    private func scrollDetail(_ step: Int) {
        detailScroll.scrollTo(y: max(0, detailOffset + detailInset + CGFloat(step) * 80))
    }

    private func announce() {
        switch selection {
        case .card(let id): onOpen(.card(id))
        case .chat: onOpen(.chat)
        default: break
        }
    }

    private func markChatSeen() {
        guard let newest = ChatUnread.newestSeen(chat), newest != chatSeen else { return }
        chatSeen = newest
        onChatSeen(newest)
        if let lists { self.lists = BoardLists(board: lists.board, now: lists.now, chatUnread: 0, projects: projects) }
    }

    // MARK: Derived

    private func refreshSections(keepingFrom previous: [BoardLists.Section]) {
        guard let lists else { return }
        let fresh = lists.sections(view)
        var refreshed: BoardLists.Row?
        if case .card(let id) = selection, let card = lists.card(id) {
            refreshed = .card(CardRowInfo(card, showProject: true, replying: lists.board.replying))
        }
        sections = LiveList.merge(previous: previous, current: fresh, selected: selection, refreshed: refreshed)
    }

    private func refreshDetail() {
        guard let lists else { detail = .none; return }
        let next: Detail
        switch selection {
        case nil: next = .none
        case .chat: next = .chat(chat.map(Message.init))
        case .project(let key): next = lists.projectDetail(key).map(Detail.project) ?? .gone
        case .waiting(let key): next = WaitingDetail(key, lists: lists).map(Detail.waiting) ?? .gone
        case .card(let id):
            guard let card = lists.card(id) else { next = .gone; break }
            next = .card(CardDetail(card, cardIDs: Set(lists.board.cards.map(\.id))))
        }
        if next != detail { detail = next }
        if let i = projectItem, (projectDetail?.items.count ?? 0) <= i { projectItem = projectDetail?.items.indices.last }
    }
}

/// The search palette's state: the query, its results by group and the highlighted one.
/// The Tell panel's width: dragged by its left edge between these sizes, 270 points to start.
public enum TellChloeWidth {
    public static let range: ClosedRange<CGFloat> = 260...520
    public static let standard: CGFloat = 270
}

public struct SearchPalette: Equatable, Sendable {
    public struct Group: Equatable, Sendable {
        public var group: Search.Group
        public var results: [Search.Result]
    }

    public var query = ""
    public var groups: [Group] = []
    public var index = 0

    /// Every result top to bottom, the path Up and Down walk.
    public var flat: [Search.Result] { groups.flatMap(\.results) }
    public var terms: [String] { Search.terms(query) }
}
