/// Everything `GET /api/cards` returns.
public typealias BoardSnapshot = Record<BoardSnapshotFields>
public struct BoardSnapshotFields: RecordFields {
    public var cards: [Card]
    public var now: String
    public var watcherLastRun: String?
    public var attack: Quest?
    /// Cards with an open Tell panel note: true once the agent has it, false while it is queued.
    public var replying: [String: Bool]
    public var claudeUsage: ClaudeUsage?
    /// Set by a server that checks Touch ID approvals.
    public var apiVersion: Int?
    public var approval: ApprovalSettings?
    /// Records left out because they could not be read, in words, cards first. Not sent by the server.
    public var skipped: [String] = []

    public enum CodingKeys: String, CodingKey, CaseIterable {
        case cards, now, watcherLastRun = "watcher_last_run", attack, replying, claudeUsage = "claude_usage"
        case apiVersion = "api_version", approval
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var skipped: [String] = []
        cards = try LossyList.decode(Card.self, from: c, forKey: .cards, label: "card", skipped: &skipped) ?? []
        now = try c.decode(String.self, forKey: .now)
        watcherLastRun = try c.decodeIfPresent(String.self, forKey: .watcherLastRun)
        attack = try c.decodeIfPresent(Quest.self, forKey: .attack)
        replying = try c.decodeIfPresent([String: Bool].self, forKey: .replying) ?? [:]
        claudeUsage = try c.decodeIfPresent(ClaudeUsage.self, forKey: .claudeUsage)
        apiVersion = try c.decodeIfPresent(Int.self, forKey: .apiVersion)
        approval = try c.decodeIfPresent(ApprovalSettings.self, forKey: .approval)
        self.skipped = skipped + (attack?.skipped ?? [])
    }
}

/// The quest file: today's ranked list and what others owe the user.
public typealias Quest = Record<QuestFields>
public struct QuestFields: RecordFields {
    public var updated: String?
    public var headline: String?
    public var items: [QuestItem]?
    public var waiting: [WaitingItem]?
    public var later: [QuestItem]?
    /// Items left out because they could not be read, in words. Not sent by the server.
    public var skipped: [String] = []
    public enum CodingKeys: String, CodingKey, CaseIterable { case updated, headline, items, waiting, later }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updated = try c.decodeIfPresent(String.self, forKey: .updated)
        headline = try c.decodeIfPresent(String.self, forKey: .headline)
        var skipped: [String] = []
        items = try LossyList.decode(QuestItem.self, from: c, forKey: .items, label: "Quest log item", skipped: &skipped)
        waiting = try LossyList.decode(WaitingItem.self, from: c, forKey: .waiting, label: "waiting item", skipped: &skipped)
        later = try LossyList.decode(QuestItem.self, from: c, forKey: .later, label: "later item", skipped: &skipped)
        self.skipped = skipped
    }
}

public typealias QuestItem = Record<QuestItemFields>
public struct QuestItemFields: RecordFields {
    public var card: String?
    public var title: String
    public var why: String?
    public var when: String?
    public var effort: OpenEnum<Effort>?
    public enum CodingKeys: String, CodingKey, CaseIterable { case card, title, why, when, effort }
}

public typealias WaitingItem = Record<WaitingItemFields>
public struct WaitingItemFields: RecordFields {
    public var person: String
    public var what: String
    public var since: String?
    /// When the answer is due. Past it, the item is late.
    public var expect: String?
    public var card: String?
    public var context: String?
    public var url: String?
    public enum CodingKeys: String, CodingKey, CaseIterable { case person, what, since, expect, card, context, url }
}

/// Claude plan usage as the status line last reported it.
public typealias ClaudeUsage = Record<ClaudeUsageFields>
public struct ClaudeUsageFields: RecordFields {
    public var at: String?
    public var fiveHour: UsageWindow?
    public var sevenDay: UsageWindow?
    public enum CodingKeys: String, CodingKey, CaseIterable { case at, fiveHour = "five_hour", sevenDay = "seven_day" }
}

public typealias UsageWindow = Record<UsageWindowFields>
public struct UsageWindowFields: RecordFields {
    public var usedPercentage: Double?
    /// Unix time in seconds.
    public var resetsAt: Double?
    public enum CodingKeys: String, CodingKey, CaseIterable { case usedPercentage = "used_percentage", resetsAt = "resets_at" }
}
