public typealias Draft = Record<DraftFields>

public enum DraftKind: String, Sendable, Hashable, CaseIterable {
    case slack
    case emailNew = "email_new"
    case emailReply = "email_reply"
    case github
    case text
}

/// Send state of one item on a card with several drafts.
public enum DraftItemStatus: String, Sendable, Hashable, CaseIterable {
    case open, sending, sent, failed
}

/// One draft as the board serves it, with the user's saved edits already merged in.
/// Which fields are set depends on `kind`.
public struct DraftFields: RecordFields {
    public var kind: OpenEnum<DraftKind>
    public var body: String
    public var label: String?

    // slack
    public var channelID: String?
    public var channelLabel: String?
    public var threadTS: String?

    // email_new
    public var to: [String]?
    public var cc: [String]?
    public var bcc: [String]?
    public var subject: String?

    // email_reply (also uses cc)
    public var threadID: String?
    public var messageID: String?
    public var replyAll: Bool?
    public var toLabel: String?

    // github
    public var repo: String?
    public var pr: Int?
    public var replyTo: Int?
    public var resolve: Bool?
    public var path: String?
    public var line: Int?
    public var side: String?
    public var commitID: String?

    // Only on items of a card with several drafts.
    public var status: OpenEnum<DraftItemStatus>?
    public var url: String?
    public var error: String?
    public var edited: Bool?

    /// What this draft would send, hashed by the server. A signed send names it back.
    public var draftSHA256: String?

    public enum CodingKeys: String, CodingKey, CaseIterable {
        case kind, body, label
        case channelID = "channel_id", channelLabel = "channel_label", threadTS = "thread_ts"
        case to, cc, bcc, subject
        case threadID = "thread_id", messageID = "message_id", replyAll = "reply_all", toLabel = "to_label"
        case repo, pr, replyTo = "reply_to", resolve, path, line, side, commitID = "commit_id"
        case status, url, error, edited, draftSHA256 = "draft_sha256"
    }
}
