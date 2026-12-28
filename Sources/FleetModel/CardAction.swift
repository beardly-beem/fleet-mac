import Foundation

/// One thing the user does to a card, as `POST /api/cards/<id>/<action>` takes it.
public enum CardAction: Equatable, Sendable {
    case save(DraftSave)
    /// Edits not yet saved go first, then the send, as on the web board.
    case send(SendScope, saveFirst: [DraftSave])
    case choose(String)
    case done, dismiss, reopen
    case snooze(until: Date)
    case reply(text: String, files: [Attachment])

    /// The board allows one request of each kind per card at a time.
    public enum Kind: String, Hashable, Sendable {
        case save, send, choose, done, dismiss, reopen, snooze, reply
    }

    public var kind: Kind {
        switch self {
        case .save: .save
        case .send: .send
        case .choose: .choose
        case .done: .done
        case .dismiss: .dismiss
        case .reopen: .reopen
        case .snooze: .snooze
        case .reply: .reply
        }
    }

    /// The JSON body the web board posts for this action. A send's body is built from the
    /// card as the server serves it right before sending (`SendRequest`), so it is not here.
    public var body: [String: JSONValue] {
        switch self {
        case .save(let save): save.body
        case .send(let scope, _):
            switch scope {
            case .draft: [:]
            case .item(let i): ["index": .number(Double(i))]
            case .all: ["all": .bool(true)]
            }
        case .choose(let choice): ["choice": .string(choice)]
        case .done, .dismiss, .reopen: [:]
        case .snooze(let until): ["until": .string(Self.iso(until))]
        case .reply(let text, let files): ["text": .string(text), "files": .array(files.map(\.json))]
        }
    }

    /// As the page's `toISOString()`: UTC with milliseconds.
    public static func iso(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// The user's edits to a draft, as the web board saves them. Address lists go as the typed text,
/// and the server splits them on commas.
public enum DraftSave: Hashable, Sendable {
    /// A card's single draft. `email` holds To, Cc, Bcc and Subject for a new email.
    case draft(body: String, email: EmailFields?)
    /// One item of a card with several drafts, with its own lines when it is a new email.
    case item(index: Int, body: String, email: EmailFields?)

    public struct EmailFields: Hashable, Sendable {
        public var to, cc, subject: String
        /// Nil when the draft has no Bcc and the user added none, so the save is the web board's.
        public var bcc: String?
        public init(to: String, cc: String, bcc: String? = nil, subject: String) {
            self.to = to
            self.cc = cc
            self.bcc = bcc
            self.subject = subject
        }

        /// Addresses as comma strings, which the server splits.
        var body: [String: JSONValue] {
            var b: [String: JSONValue] = ["to": .string(to), "cc": .string(cc), "subject": .string(subject)]
            if let bcc { b["bcc"] = .string(bcc) }
            return b
        }
    }

    public var body: [String: JSONValue] {
        switch self {
        case .draft(let body, let email):
            return ["body": .string(body)].merging(email?.body ?? [:]) { a, _ in a }
        case .item(let i, let body, let email):
            return ["index": .number(Double(i)), "body": .string(body)].merging(email?.body ?? [:]) { a, _ in a }
        }
    }
}

/// What the server answered. Sends answer 200 with `ok: false` when the connector failed.
public struct ActionResult: Decodable, Equatable, Sendable {
    public var ok: Bool
    public var error: String?
    public var url: String?
    /// For chat and the Tell panel: whether the agent was woken now.
    public var delivered: Bool?

    public init(ok: Bool, error: String? = nil, url: String? = nil, delivered: Bool? = nil) {
        self.ok = ok
        self.error = error
        self.url = url
        self.delivered = delivered
    }
}

/// How an action ended, in the words the board shows.
public enum ActionOutcome: Equatable, Sendable {
    case done(ActionResult)
    /// The request did not go through, or the server said no. The text is shown as is.
    case failed(String)

    /// The line to show under the drafts, the choices or the box, or nil when there is none.
    public func message(for kind: CardAction.Kind) -> String? {
        switch self {
        case .failed(let text): return text
        case .done(let r) where !r.ok: return kind == .send ? "Send failed: " + (r.error ?? "unknown error") : r.error
        case .done(let r) where kind == .reply && r.delivered == false: return Conversation.notDeliveredOnCard
        case .done: return nil
        }
    }
}

/// The one-request-per-action rule: a second request of the same kind on the same card waits
/// for nothing and does nothing.
public struct InFlight: Sendable, Equatable {
    public struct Key: Hashable, Sendable {
        public var cardID: String
        public var kind: CardAction.Kind
        public init(_ cardID: String, _ kind: CardAction.Kind) {
            self.cardID = cardID
            self.kind = kind
        }
    }

    /// What runs, with a label for the button (the choice that shows "Working...").
    private var running: [Key: String] = [:]

    public init() {}

    /// False when the same kind already runs on the card.
    public mutating func begin(_ key: Key, label: String = "") -> Bool {
        guard running[key] == nil else { return false }
        running[key] = label
        return true
    }

    public mutating func end(_ key: Key) {
        running[key] = nil
    }

    public func busy(_ cardID: String, _ kind: CardAction.Kind) -> Bool {
        running[Key(cardID, kind)] != nil
    }

    /// True while any action runs on the card.
    public func busy(_ cardID: String) -> Bool {
        running.keys.contains { $0.cardID == cardID }
    }

    public func label(_ cardID: String, _ kind: CardAction.Kind) -> String? {
        running[Key(cardID, kind)]
    }
}
