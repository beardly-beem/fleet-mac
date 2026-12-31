/// The address and subject lines of a new email.
public enum EmailPart: Hashable, Sendable, CaseIterable {
    case to, cc, bcc, subject

    /// What a draft holds for this line: addresses joined as the page shows them.
    func value(in d: Draft?) -> String {
        switch self {
        case .subject: d?.subject ?? ""
        default: (addresses(in: d) ?? []).joined(separator: ", ")
        }
    }

    /// The addresses a draft holds for an address line. Nil for the subject.
    func addresses(in d: Draft?) -> [String]? {
        switch self {
        case .to: d?.to ?? []
        case .cc: d?.cc ?? []
        case .bcc: d?.bcc ?? []
        case .subject: nil
        }
    }
}

/// One editable field of a card's drafts: the single draft's, or item i's on a card with several.
public enum DraftField: Hashable, Sendable {
    case body
    case email(EmailPart)
    /// The body of item `i` on a card with several drafts.
    case item(Int)
    /// An address or subject line of item `i`, a new email.
    case itemEmail(Int, EmailPart)

    /// The draft's message box, where the keyboard goes for any of its fields.
    public var messageBox: DraftField {
        switch self {
        case .body, .email: .body
        case .item(let i), .itemEmail(let i, _): .item(i)
        }
    }

    /// The item this field belongs to, on a card with several drafts.
    var index: Int? {
        switch self {
        case .body, .email: nil
        case .item(let i), .itemEmail(let i, _): i
        }
    }
}

/// The user's unsaved edits to one card's drafts. Only fields that differ from what the server
/// serves are held, so a refetch never loses an edit and a saved edit drops out by itself.
///
/// Each edit remembers the board's text it started from. When the board's text moves on under
/// an edit (the agent rewrote the draft), the item is changed on the board: the user picks Use new or
/// Keep mine before it saves or sends, so nothing goes out that differs from both. An edit whose
/// draft is gone (a single draft became several, or the other way round) is set aside for the user
/// to copy or discard, and never saved.
public struct DraftEdits: Hashable, Sendable {
    private struct Edit: Hashable, Sendable {
        var text: String
        /// What the server served for the field when the user started this edit.
        var base: String
    }

    private var values: [DraftField: Edit] = [:]
    /// The text of edits whose draft is gone from the card.
    public private(set) var setAside: String?

    /// The line a save or send gives while an item changed on the board and the user has not picked.
    public static let pickFirst = "This draft changed on the board. Pick Use new or Keep mine first."

    public init() {}

    private static func draft(_ field: DraftField, on card: Card) -> Draft? {
        guard let i = field.index else { return card.draft }
        return card.drafts.flatMap { $0.indices.contains(i) ? $0[i] : nil }
    }

    /// What the server serves for a field.
    public static func served(_ field: DraftField, on card: Card) -> String {
        let d = draft(field, on: card)
        switch field {
        case .body, .item: return d?.body ?? ""
        case .email(let p), .itemEmail(_, let p): return p.value(in: d)
        }
    }

    /// Whether the server already holds `text`. Address lines compare as the server splits
    /// them, on commas with spaces and empty entries dropped.
    static func holds(_ field: DraftField, _ text: String, on card: Card) -> Bool {
        switch field {
        case .email(let p), .itemEmail(_, let p):
            if let held = p.addresses(in: draft(field, on: card)) { return addresses(text) == held }
            return text == served(field, on: card)
        default:
            return text == served(field, on: card)
        }
    }

    static func addresses(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// What the field shows: the user's edit, or the served value.
    public func value(_ field: DraftField, on card: Card) -> String {
        values[field]?.text ?? Self.served(field, on: card)
    }

    public mutating func set(_ field: DraftField, _ text: String, on card: Card) {
        values[field] = Self.holds(field, text, on: card)
            ? nil : Edit(text: text, base: values[field]?.base ?? Self.served(field, on: card))
    }

    public var isEmpty: Bool { values.isEmpty && setAside == nil }

    public func isDirty(_ field: DraftField) -> Bool { values[field] != nil }

    /// Whether the single draft's Save edits has anything to save.
    public var draftIsDirty: Bool { values.keys.contains { $0.index == nil } }

    /// Whether item `i` has anything to save.
    public func itemIsDirty(_ i: Int) -> Bool { values.keys.contains { $0.index == i } }

    /// Whether the board's text of the single draft (nil) or item `i` moved on under the user's edits.
    public func changedOnBoard(_ index: Int?, on card: Card) -> Bool {
        values.contains { $0.key.index == index && $0.value.base != Self.served($0.key, on: card) }
    }

    /// Whether a save or send of `scope` must wait for the user to pick.
    public func changedOnBoard(before scope: SendScope, on card: Card) -> Bool {
        switch scope {
        case .draft: changedOnBoard(nil, on: card)
        case .item(let i): changedOnBoard(i, on: card)
        case .all: values.contains { $0.value.base != Self.served($0.key, on: card) }
        }
    }

    /// Use new: drops the user's edits to the item, so it shows the board's text.
    public mutating func useServed(_ index: Int?) {
        values = values.filter { $0.key.index != index }
    }

    /// Keep mine: The user's edits to the item now stand against the board's current text.
    public mutating func keepMine(_ index: Int?, on card: Card) {
        for (field, edit) in values where field.index == index {
            values[field] = Edit(text: edit.text, base: Self.served(field, on: card))
        }
    }

    public mutating func discardSetAside() { setAside = nil }

    /// The lines a save sends for a new email, with every line's current value.
    private func email(_ d: Draft?, on card: Card, _ field: (EmailPart) -> DraftField) -> DraftSave.EmailFields? {
        guard d?.kind == .known(.emailNew) else { return nil }
        let bcc = value(field(.bcc), on: card)
        return DraftSave.EmailFields(to: value(field(.to), on: card), cc: value(field(.cc), on: card),
                                     bcc: bcc.isEmpty && (d?.bcc ?? []).isEmpty ? nil : bcc, subject: value(field(.subject), on: card))
    }

    /// The saves that bring the server up to date, in the order the web board makes them.
    public func saves(on card: Card) -> [DraftSave] {
        if let d = card.draft {
            guard draftIsDirty else { return [] }
            return [.draft(body: value(.body, on: card), email: email(d, on: card) { .email($0) })]
        }
        return Set(values.keys.compactMap(\.index)).sorted().map { i in
            .item(index: i, body: value(.item(i), on: card), email: email(Self.draft(.item(i), on: card), on: card) { .itemEmail(i, $0) })
        }
    }

    /// The saves a send needs first: the draft's, the item's, or every item's for Send all.
    public func saves(before scope: SendScope, on card: Card) -> [DraftSave] {
        saves(on: card).filter {
            switch (scope, $0) {
            case (.item(let i), .item(let j, _, _)): i == j
            case (.item, .draft): false
            default: true
            }
        }
    }

    /// Drops edits the server now holds and edits to items already sent, and sets aside edits
    /// whose draft is gone.
    public func pruned(on card: Card) -> DraftEdits {
        var copy = DraftEdits()
        var gone = setAside.map { [$0] } ?? []
        for (field, edit) in values.sorted(by: { "\($0.key)" < "\($1.key)" }) {
            if Self.draft(field, on: card) == nil {
                if !edit.text.isEmpty { gone.append(edit.text) }
                continue
            }
            if Self.holds(field, edit.text, on: card) { continue }
            if let i = field.index, card.drafts?[i].status == .known(.sent) { continue }
            copy.values[field] = edit
        }
        copy.setAside = gone.isEmpty ? nil : gone.joined(separator: "\n\n")
        return copy
    }
}
