import Foundation

/// Everything the card detail shows, read only, by the web board's rules.
public struct CardDetail: Sendable, Hashable {
    public struct Meta: Sendable, Hashable {
        public var status: Chip
        public var source: Chip
        public var project: Chip?
        public var created: RelativeTime
        public var updated: RelativeTime?
        public var sourceURL: String?
        public var snoozedUntil: String?
    }

    public enum Body: Sendable, Hashable {
        /// Background, What I found and Recommendation, each parsed.
        case sections([Section])
        /// A card from before the three sections: its Markdown without the top title line.
        case legacy([MarkdownBlock])
    }

    public struct Section: Sendable, Hashable {
        public var title: String
        public var blocks: [MarkdownBlock]
    }

    public struct Field: Sendable, Hashable {
        public var label: String
        public var value: String
        /// Which draft field the user edits here.
        public var field: DraftField
    }

    public struct ActivityLine: Sendable, Hashable {
        public var when: String
        public var text: [InlineRun]
    }

    public enum Decision: Sendable, Hashable {
        /// The choices on an open card. The first is the primary one.
        case open([String])
        case chosen(String)
    }

    public struct DraftItem: Sendable, Hashable {
        /// "Draft" for a single draft, "1. Label" for an item of several.
        public var heading: String
        /// Where it goes, with the names in bold, as the board writes it.
        public var target: [InlineRun]
        /// Sent (with its View link), Send failed, or Edited.
        public var chip: Chip?
        public var sentURL: String?
        public var error: String?
        /// To, Cc, Bcc and Subject, for a new email only. Bcc shows on a draft that cannot be
        /// edited only when it has addresses.
        public var emailFields: [Field]
        public var body: String
        /// The message box: the single draft's body, or item i's.
        public var field: DraftField
        /// Send shows. Off for text drafts, sent items and closed, sending or invalid cards.
        public var canSend: Bool
        /// The boxes take edits and Save edits shows.
        public var editable: Bool
        /// A text draft: Copy instead of Send.
        public var copyable: Bool
        /// Item i on a card with several drafts, for Send and Save.
        public var index: Int?
    }

    public struct Drafts: Sendable, Hashable {
        /// "Draft" or "Drafts (1 of 3 sent)".
        public var title: String
        /// The count Send all would send, when it would show.
        public var sendAll: Int?
        public var items: [DraftItem]
    }

    public var id: String
    public var title: String
    public var meta: Meta
    public var closed: Bool
    /// "This card has problems the chief should fix: ...", when it has any.
    public var invalid: String?
    public var body: Body
    public var decision: Decision?
    public var drafts: Drafts?
    /// Newest first, with the user's own notes left out.
    public var activity: [ActivityLine]
    /// The user's notes and the agent's replies on the card, oldest first: the Tell panel log.
    public var conversation: [Message]

    public init(_ card: Card, cardIDs: Set<String>, zone: TimeZone = .current) {
        let citations = Citation.numbered(card.sources)
        let md = { (s: String?) in Markdown.parse(s, cardIDs: cardIDs, citations: citations) }
        id = card.id
        title = card.title
        closed = BoardLists.isClosed(card)
        meta = Meta(status: CardChips.status(card), source: CardChips.source(card), project: CardChips.project(card),
                    created: RelativeTime("Created ", card.created),
                    updated: CardChips.updated(card, short: false), sourceURL: card.sourceURL,
                    snoozedUntil: card.status == .known(.snoozed) && card.snoozeUntil != nil
                        ? "Snoozed until " + TimeText.when(card.snoozeUntil, zone: zone) : nil)
        let problems = card.invalid ?? []
        invalid = problems.isEmpty ? nil : "This card has problems the chief should fix: " + problems.joined(separator: "; ")
        if let legacy = card.legacyMarkdown {
            body = .legacy(md(legacy.replacing(/^# .*\n/, with: "", maxReplacements: 1)))
        } else {
            body = .sections([Section(title: "Background", blocks: md(card.background)),
                              Section(title: "What I found", blocks: md(card.found)),
                              Section(title: "Recommendation", blocks: md(card.recommendation))])
        }
        if let choices = card.choices, !choices.isEmpty, !closed { decision = .open(choices) }
        else if let choice = card.choice { decision = .chosen(choice) }
        drafts = Self.drafts(card)
        activity = (card.log ?? []).filter { !$0.what.hasPrefix("User: ") }.reversed()
            .map { ActivityLine(when: TimeText.when($0.at, zone: zone), text: Markdown.inline($0.what, cardIDs: cardIDs)) }
        conversation = Message.conversation(card)
    }

    private static func drafts(_ card: Card) -> Drafts? {
        let closed = BoardLists.isClosed(card)
        let canAct = !closed && card.status != .known(.sending) && (card.invalid ?? []).isEmpty
        if let d = card.draft {
            var it = item(d, heading: "Draft", chip: card.edited == true ? Chip("Edited") : nil, field: .body,
                          editable: !closed) { .email($0) }
            it.copyable = d.kind == .known(.text)
            it.canSend = !it.copyable && canAct
            return Drafts(title: "Draft", sendAll: nil, items: [it])
        }
        guard let drafts = card.drafts, !drafts.isEmpty else { return nil }
        let unsent = drafts.filter { $0.status != .known(.sent) }.count
        let items = drafts.enumerated().map { i, d -> DraftItem in
            let sent = d.status == .known(.sent)
            let chip: Chip? = sent ? Chip("Sent", .green) : d.status == .known(.failed) ? Chip("Send failed", .red)
                : d.edited == true ? Chip("Edited") : nil
            let label = d.label ?? DraftTarget.runs(d).map(\.text).joined()
            var it = item(d, heading: "\(i + 1). \(label)", chip: chip, field: .item(i), editable: !sent && canAct) { .itemEmail(i, $0) }
            it.index = i
            it.canSend = !sent && canAct
            it.sentURL = sent ? d.url : nil
            it.error = sent || d.error?.isEmpty != false ? nil : d.error
            return it
        }
        return Drafts(title: "Drafts (\(drafts.count - unsent) of \(drafts.count) sent)",
                      sendAll: canAct && unsent > 0 ? unsent : nil, items: items)
    }

    private static func item(_ d: Draft, heading: String, chip: Chip?, field: DraftField, editable: Bool,
                             emailField: (EmailPart) -> DraftField) -> DraftItem {
        let labels: [(String, EmailPart)] = [("To", .to), ("Cc", .cc), ("Bcc", .bcc), ("Subject", .subject)]
        let email = d.kind == .known(.emailNew)
            ? labels.filter { editable || $0.1 != .bcc || !(d.bcc ?? []).isEmpty }
                .map { Field(label: $0.0, value: $0.1.value(in: d), field: emailField($0.1)) }
            : []
        return DraftItem(heading: heading, target: DraftTarget.runs(d), chip: chip, emailFields: email, body: d.body,
                         field: field, canSend: false, editable: editable, copyable: false)
    }
}

/// Where a draft goes, in the board's words, with names in bold.
public enum DraftTarget {
    public static func runs(_ d: Draft) -> [InlineRun] {
        let b = { (s: String) in InlineRun(s, bold: true) }
        let t = { (s: String) in InlineRun(s) }
        switch d.kind {
        case .known(.slack):
            return [t("Slack: "), b(d.channelLabel ?? d.channelID ?? "")] + (d.threadTS == nil ? [] : [t(" (in thread)")])
        case .known(.emailNew):
            let cc = d.cc ?? [], bcc = d.bcc ?? []
            return [t("Email to "), b((d.to ?? []).joined(separator: ", "))] + (cc.isEmpty ? [] : [t(" cc " + cc.joined(separator: ", "))])
                + (bcc.isEmpty ? [] : [t(" bcc " + bcc.joined(separator: ", "))])
        case .known(.github):
            return [t("GitHub: "), b("\(d.repo ?? "")#\(d.pr.map(String.init) ?? "")")] + (d.replyTo == nil ? [] : [t(" (reply in review thread)")])
        case .known(.emailReply):
            return [t("Email reply" + (d.replyAll == true ? " to all" : ""))] + (d.toLabel.map { [t(" to "), b($0)] } ?? [])
        case .known(.text), .unknown:
            return [t("Text to copy")]
        }
    }
}

/// One message in a conversation: the chat, or a card's Tell panel log.
public struct Message: Hashable, Sendable {
    public var fromChloe: Bool
    public var at: String
    public var text: String
    /// Paths on the board's Mac, served by `GET /api/upload?p=`.
    public var files: [String]
    /// The card's sources, which the agent's replies on the card cite as [n].
    public var citations: [Int: Citation]

    /// The user's notes from the card's log and the agent's replies from its thread, oldest first.
    public static func conversation(_ card: Card?) -> [Message] {
        let marker = "Attachments (open each with the Read tool):"
        let user = (card?.log ?? []).filter { $0.what.hasPrefix("User: ") }.map { l -> Message in
            let parts = l.what.dropFirst(6).components(separatedBy: marker)
            let paths = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let files = paths.isEmpty ? [] : paths.split(separator: /\s+(?=\/)/).map(String.init)
            return Message(fromChloe: false, at: l.at, text: parts[0].trimmingCharacters(in: .whitespacesAndNewlines), files: files)
        }
        let citations = Citation.numbered(card?.sources)
        let chloe = (card?.thread ?? []).map { Message(fromChloe: true, at: $0.at, text: $0.text, files: [], citations: citations) }
        return (user + chloe).enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
    }

    /// Whether this is the board's copy of a note the user just sent: theirs, from the same minute or
    /// later, with the same words. The board keeps a card note on one line, so spacing is ignored.
    public func isCopy(of sent: Message) -> Bool {
        func words(_ t: String) -> String { t.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return !fromChloe && at >= sent.at.prefix(16) && words(text).contains(words(sent.text))
    }

    /// The text as the board shows it: the agent's as Markdown, the user's as they typed it. Card ids
    /// (`cardIDs`, the cards on the board) and Linear issue ids become links, bold or not,
    /// and in the agent's text each [n] citing a source becomes a citation.
    public func blocks(cardIDs: Set<String>) -> [MarkdownBlock] {
        fromChloe ? Markdown.parse(text, cardIDs: cardIDs, citations: citations) : Markdown.message(text, cardIDs: cardIDs)
    }

    public init(fromChloe: Bool, at: String, text: String, files: [String], citations: [Int: Citation] = [:]) {
        self.fromChloe = fromChloe
        self.at = at
        self.text = text
        self.files = files
        self.citations = citations
    }

    public init(_ chat: ChatMessage) {
        self.init(fromChloe: chat.from == .known(.chloe), at: chat.at, text: chat.text, files: chat.files ?? [])
    }

    /// A file's name without the upload prefix the server adds.
    public static func fileName(_ path: String) -> String {
        let base = path.split(separator: "/").last.map(String.init) ?? path
        return base.replacing(/^\d{8}T\d{6}-[0-9a-f]{6}-/, with: "")
    }
}

/// Everything the waiting detail shows.
public struct WaitingDetail: Sendable, Hashable {
    public var key: WaitingKey
    public var what: String
    /// "Waiting on Robin", orange when late.
    public var person: Chip
    /// "since today" or "for 4 days (since Dec 3)".
    public var since: String?
    /// "Due Mon, Dec 9, ..." or "Overdue, was due ...".
    public var due: String?
    public var url: String?
    public var context: [MarkdownBlock]?
    public static let noContext = "\(AgentName.current) has not added context for this one yet. Ask on any related card, or in the chief pane."
    public var relatedCard: Related?
    public var others: [Related]
    /// Notes about a waiting item travel on its card, framed with what it is about.
    public var conversation: [Message]
    public static let noCardNote = "This item has no related card, so a note cannot reach \(AgentName.midSentence) from here yet. Use the chat, and \(AgentName.midSentence) will link a card."

    public init?(_ key: WaitingKey, lists: BoardLists, zone: TimeZone = .current) {
        guard let w = lists.waitingItem(key) else { return nil }
        let late = lists.isLate(w)
        self.key = key
        what = w.what
        person = Chip("Waiting on \(w.person)", late ? .orange : .plain)
        since = TimeText.daysSince(w.since, now: lists.now).map {
            $0 == 0 ? "since today" : "for \($0) \($0 == 1 ? "day" : "days") (since \(TimeText.shortDate(w.since, zone: zone)))"
        }
        due = w.expect.map { _ in (late ? "Overdue, was due " : "Due ") + TimeText.when(w.expect, zone: zone) }
        url = w.url
        let ids = Set(lists.board.cards.map(\.id))
        context = (w.context ?? "").isEmpty ? nil : Markdown.parse(w.context, cardIDs: ids)
        let card = lists.card(w.card)
        relatedCard = card.map { Related(selection: .card($0.id), title: $0.title) }
        others = lists.waiting.filter { $0.person == w.person && WaitingKey($0) != key }
            .map { Related(selection: .waiting(WaitingKey($0)), title: $0.what) }
        conversation = Message.conversation(card)
    }

    /// A button that opens another card or waiting item.
    public struct Related: Sendable, Hashable {
        public var selection: Selection
        public var title: String
    }
}
