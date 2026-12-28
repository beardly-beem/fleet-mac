import FleetModel
import Foundation
import Observation

/// What the native board's actions hold between clicks: what runs, the lines to show, the user's
/// unsaved draft edits and the unsent text and files of each conversation. The work goes out
/// through `runner` and `chatRunner`, so the views never talk to the server.
@MainActor
@Observable
public final class ActionsModel {
    /// Where a message shows: under the drafts, under the choices, under the card's buttons, or
    /// under a box to the agent.
    public enum Slot: Hashable, Sendable {
        case drafts(String), choice(String), controls(String)
        case composer(Conversation)
    }

    /// One box to the agent: what the user typed and attached, and whether it is on its way.
    public struct Composer: Equatable, Sendable {
        public var text = ""
        public var files: [Attachment] = []
        public var sending = false
        public var canSend: Bool { !sending && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty) }
    }

    public private(set) var inFlight = InFlight()
    public private(set) var messages: [Slot: String] = [:]
    public private(set) var edits: [String: DraftEdits] = [:]
    public private(set) var composers: [Conversation: Composer] = [:]
    /// The user's note on its way, shown in its log at once, until the board's copy arrives.
    public private(set) var pending: [Conversation: Message] = [:]

    /// A log with the user's note on its way at the end, unless the log has it already.
    public func withPending(_ log: [Message], for c: Conversation) -> [Message] {
        guard let note = pending[c], onItsWay(log, for: c) else { return log }
        return log + [note]
    }

    /// The user's note is sent and the board's log does not hold it yet.
    func onItsWay(_ log: [Message], for c: Conversation) -> Bool {
        guard let note = pending[c] else { return false }
        return !log.contains { $0.isCopy(of: note) }
    }

    /// What shows under the log: the dots from Send until the board takes over, then its state.
    public func replyState(_ log: [Message], for c: Conversation, board: ReplyState?) -> ReplyState? {
        ReplyState.shown(sending: composer(c).sending, onItsWay: onItsWay(log, for: c), board: board)
    }

    /// Runs one card action on the server. The app passes its action store.
    public var runner: (CardAction, String) async -> ActionOutcome = { _, _ in .failed("Not connected to the board.") }
    /// Told of every answer the server gave, so the board can show a confirmed send at once.
    public var onConfirmed: (CardAction, String, ActionResult) -> Void = { _, _, _ in }
    /// Posts a chat message.
    public var chatRunner: (String, [Attachment]) async -> ActionOutcome = { _, _ in .failed("Not connected to the board.") }
    /// Runs a stop and gives the line to show under the box, if any.
    public var stopRunner: (StopTarget) async -> String? = { _ in "Not connected to the board." }
    /// Boxes whose Stop is on its way, so a second press does nothing.
    public private(set) var stopping: Set<Conversation> = []

    public init() {}

    // MARK: Card actions

    public func busy(_ cardID: String, _ kind: CardAction.Kind) -> Bool { inFlight.busy(cardID, kind) }

    /// Runs `action` unless the same kind already runs on the card: a second click does nothing.
    public func run(_ action: CardAction, on cardID: String) async {
        let key = InFlight.Key(cardID, action.kind)
        var label = ""
        if case .choose(let choice) = action { label = choice }
        guard inFlight.begin(key, label: label) else { return }
        let slot = Self.slot(for: action.kind, cardID: cardID)
        messages[slot] = nil
        let outcome = await runner(action, cardID)
        if case .done(let result) = outcome { onConfirmed(action, cardID, result) }
        inFlight.end(key)
        messages[slot] = outcome.message(for: action.kind)
    }

    public func message(_ slot: Slot) -> String? { messages[slot] }

    static func slot(for kind: CardAction.Kind, cardID: String) -> Slot {
        switch kind {
        case .send, .save: .drafts(cardID)
        case .choose: .choice(cardID)
        case .reply: .composer(.card(cardID))
        case .done, .dismiss, .reopen, .snooze: .controls(cardID)
        }
    }

    // MARK: Drafts

    public func value(_ field: DraftField, on card: Card) -> String {
        (edits[card.id] ?? DraftEdits()).value(field, on: card)
    }

    public func edit(_ field: DraftField, _ text: String, on card: Card) {
        update(card.id) { $0.set(field, text, on: card) }
    }

    public func isDirty(_ field: DraftField, on cardID: String) -> Bool {
        guard let e = edits[cardID] else { return false }
        switch field {
        case .body: return e.draftIsDirty
        case .item(let i): return e.itemIsDirty(i)
        default: return e.isDirty(field)
        }
    }

    /// Whether the board's text of the single draft (nil) or item `index` moved on under the user's edits.
    public func changedOnBoard(_ index: Int?, on card: Card) -> Bool {
        edits[card.id]?.changedOnBoard(index, on: card) ?? false
    }

    /// Use new: the item shows the board's text and the user's edits to it go.
    public func useNew(_ card: Card, index: Int?) {
        update(card.id) { $0.useServed(index) }
    }

    /// Keep mine: The user's edits stay, to be saved and sent over the board's new text.
    public func keepMine(_ card: Card, index: Int?) {
        update(card.id) { $0.keepMine(index, on: card) }
    }

    /// The user's edits to a draft that is gone from the card.
    public func setAside(_ cardID: String) -> String? { edits[cardID]?.setAside }

    public func discardSetAside(_ cardID: String) {
        update(cardID) { $0.discardSetAside() }
    }

    private func update(_ cardID: String, _ change: (inout DraftEdits) -> Void) {
        var e = edits[cardID] ?? DraftEdits()
        change(&e)
        edits[cardID] = e.isEmpty ? nil : e
    }

    /// True, with the line under the drafts, when the scope changed on the board and the user has not picked.
    private func mustPick(_ card: Card, _ scope: SendScope) -> Bool {
        guard edits[card.id]?.changedOnBoard(before: scope, on: card) == true else { return false }
        messages[.drafts(card.id)] = DraftEdits.pickFirst
        return true
    }

    /// Saves the draft's edits, or item `index`'s.
    public func save(_ card: Card, index: Int? = nil) async {
        if mustPick(card, index.map(SendScope.item) ?? .all) { return }
        let saves = (edits[card.id] ?? DraftEdits()).saves(on: card).filter {
            guard let index else { return true }
            if case .item(let i, _, _) = $0 { return i == index } else { return false }
        }
        for save in saves { await run(.save(save), on: card.id) }
    }

    /// Sends with the scope's unsaved edits saved first.
    public func send(_ card: Card, _ scope: SendScope) async {
        if mustPick(card, scope) { return }
        await run(.send(scope, saveFirst: (edits[card.id] ?? DraftEdits()).saves(before: scope, on: card)), on: card.id)
    }

    /// A new board: edits the server now holds, or that can no longer be sent, drop out.
    func absorb(_ board: BoardSnapshot) {
        for (id, e) in edits {
            guard let card = board.cards.first(where: { $0.id == id }) else { edits[id] = nil; continue }
            let pruned = BoardLists.isClosed(card) ? DraftEdits() : e.pruned(on: card)
            edits[id] = pruned.isEmpty ? nil : pruned
        }
    }

    // MARK: Conversations

    public func composer(_ c: Conversation) -> Composer { composers[c] ?? Composer() }

    public func setText(_ text: String, for c: Conversation) {
        composers[c, default: Composer()].text = text
    }

    /// Adds files under the web board's limits. A file over a limit is left out with its message.
    public func attach(_ files: [Attachment], to c: Conversation) {
        let added = Attachments.add(files, to: composer(c).files)
        composers[c, default: Composer()].files = added.list
        messages[.composer(c)] = added.message
    }

    public func removeFile(at index: Int, from c: Conversation) {
        guard composer(c).files.indices.contains(index) else { return }
        composers[c, default: Composer()].files.remove(at: index)
    }

    /// Sends the box: to the chat, or to the card (a waiting item's note goes to its card, framed).
    /// On success the box clears and the status line says when the agent gets it. On failure the
    /// text and files stay, with the error.
    /// Stops what the box's Stop button stands for. A second press while one runs does nothing.
    public func stop(_ c: Conversation, _ target: StopTarget) async {
        guard stopping.insert(c).inserted else { return }
        messages[.composer(c)] = nil
        messages[.composer(c)] = await stopRunner(target)
        stopping.remove(c)
    }

    public func sendMessage(_ c: Conversation, toCard cardID: String?) async {
        let box = composer(c)
        guard box.canSend else { return }
        let text = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The note leaves the box and shows in the log at once; the agent's dots say it is on its way.
        pending[c] = text.isEmpty ? nil : Message(fromChloe: false, at: Date().formatted(.iso8601), text: text, files: [])
        composers[c] = Composer(sending: true)
        messages[.composer(c)] = nil
        let outcome: ActionOutcome
        if c == .chat {
            outcome = await chatRunner(text, box.files)
        } else if let cardID {
            outcome = await runner(.reply(text: c.framed(text), files: box.files), cardID)
        } else {
            outcome = .failed(WaitingDetail.noCardNote)
        }
        composers[c, default: Composer()].sending = false
        switch outcome {
        case .done(let r) where r.ok:
            messages[.composer(c)] = r.delivered == false ? (c == .chat ? Conversation.notDeliveredInChat : Conversation.notDeliveredOnCard) : nil
            // Shown until the board's copy is in the log (withPending stops adding it then), and
            // dropped after a minute whatever happens, so a note the board never lists goes too.
            let note = pending[c]
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(60))
                if self?.pending[c] == note { self?.pending[c] = nil }
            }
        default:
            // Not sent: the note goes back in the box, unless the user has typed a new one.
            pending[c] = nil
            if composers[c]?.text.isEmpty != false, composers[c]?.files.isEmpty != false {
                composers[c, default: Composer()].text = box.text
                composers[c, default: Composer()].files = box.files
            }
            messages[.composer(c)] = outcome.message(for: .reply)
        }
    }
}
