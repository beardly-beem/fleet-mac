public typealias Card = Record<CardFields>

public enum CardSource: String, Sendable, Hashable, CaseIterable {
    case slack, gmail, email, github, linear, calendar, promise, watcher, card, other
}

public enum CardStatus: String, Sendable, Hashable, CaseIterable {
    case open, snoozed, sending, sent, done, dismissed, failed
}

public enum Effort: String, Sendable, Hashable, CaseIterable {
    case quick, focus
}

/// One card as `GET /api/cards` serves it: the chief's card file plus the board's state for it.
public struct CardFields: RecordFields {
    // Card text and metadata
    public var id: String
    public var title: String
    public var source: OpenEnum<CardSource>
    public var sourceURL: String?
    public var effort: OpenEnum<Effort>?
    public var background: String?
    public var found: String?
    public var recommendation: String?
    public var legacyMarkdown: String?
    public var project: Project?
    /// A prep card's meeting start, ISO 8601 in UTC. Optional: the Quest log's `when` stands in.
    public var meetingStart: String?
    /// What the card's text cites as [n], numbered from 1.
    public var sources: [CardSourceLink]?

    // Decisions
    public var choices: [String]?
    public var choice: String?

    // Drafts: a card has `draft` or `drafts`, not both.
    public var draft: Draft?
    public var drafts: [Draft]?

    // Card state from the server
    public var thread: [ThreadMessage]?
    public var owner: Owner?
    public var created: String
    public var updated: String?
    public var invalid: [String]?
    public var status: OpenEnum<CardStatus>
    public var snoozeUntil: String?
    public var edited: Bool?
    public var log: [LogEntry]?
    public var closedAt: String?

    // Server-action fields. The app decodes them but does not act on them.
    public var task: String?
    public var patch: String?
    public var patchSHA256: String?
    public var patchArgs: [String]?
    public var onto: Onto?

    public enum CodingKeys: String, CodingKey, CaseIterable {
        case id, title, source, sourceURL = "source_url", effort, background, found, recommendation
        case legacyMarkdown = "legacy_markdown", project, meetingStart = "meeting_start", sources
        case choices, choice, draft, drafts
        case thread, owner, created, updated, invalid, status, snoozeUntil = "snooze_until", edited, log
        case closedAt = "closed_at"
        case task, patch, patchSHA256 = "patch_sha256", patchArgs = "patch_args", onto
    }
}

public typealias Project = Record<ProjectFields>
public struct ProjectFields: RecordFields {
    public var name: String
    public var url: String?
    public enum CodingKeys: String, CodingKey, CaseIterable { case name, url }
}

/// One of the agent's replies on the card's Tell panel thread.
public typealias ThreadMessage = Record<ThreadMessageFields>
public struct ThreadMessageFields: RecordFields {
    public var at: String
    public var text: String
    public enum CodingKeys: String, CodingKey, CaseIterable { case at, text }
}

/// Which chief session is working on the card, and since when.
public typealias Owner = Record<OwnerFields>
public struct OwnerFields: RecordFields {
    public var session: String
    public var at: String
    public enum CodingKeys: String, CodingKey, CaseIterable { case session, at }
}

public typealias LogEntry = Record<LogEntryFields>
public struct LogEntryFields: RecordFields {
    public var at: String
    public var what: String
    public enum CodingKeys: String, CodingKey, CaseIterable { case at, what }
}

/// Where "Force-push onto my PR" pushes.
public typealias Onto = Record<OntoFields>
public struct OntoFields: RecordFields {
    public var branch: String?
    public var lease: String?
    public var pr: String?
    public enum CodingKeys: String, CodingKey, CaseIterable { case branch, lease, pr }
}
