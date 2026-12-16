import Foundation

/// What the app knows of the board's projects.
public enum ProjectsState: Equatable, Sendable {
    /// Not fetched yet.
    case unknown
    /// The board has no `/api/projects`: the projects patch is not applied.
    case missing
    case loaded(ProjectsSummary)

    public var summary: ProjectsSummary? {
        if case .loaded(let s) = self { s } else { nil }
    }
}

/// The board's `GET /api/projects`: one summary per project, what matched none, and the age
/// of the Linear copy the board keeps.
public struct ProjectsSummary: Decodable, Equatable, Sendable {
    public var projects: [ProjectSummary]
    public var other: Bucket
    public var linear: Freshness

    public struct Bucket: Decodable, Equatable, Sendable {
        public var cards: [ProjectCard]
        public var tasks: [ProjectTask]
        public var waiting: [ProjectWaiting]
    }

    public struct Freshness: Decodable, Equatable, Sendable {
        public var fetchedAt: String?
        public var ageSeconds: Int?
        public var error: String?
        public var errorAt: String?

        public init(fetchedAt: String?, ageSeconds: Int?, error: String?, errorAt: String?) {
            self.fetchedAt = fetchedAt
            self.ageSeconds = ageSeconds
            self.error = error
            self.errorAt = errorAt
        }

        enum CodingKeys: String, CodingKey {
            case fetchedAt = "fetched_at", ageSeconds = "age_seconds", error, errorAt = "error_at"
        }
    }
}

public struct ProjectSummary: Decodable, Equatable, Sendable {
    /// The Linear slug id, or `name:<name>` for a project with no link.
    public var key: String
    public var name: String
    public var url: String?
    /// "project" or "initiative".
    public var kind: String
    public var inRegistry: Bool
    public var target: String?
    public var linear: LinearProject?
    public var cards: [ProjectCard]
    public var tasks: [ProjectTask]
    public var waiting: [ProjectWaiting]
    public var lastChange: String?

    enum CodingKeys: String, CodingKey {
        case key, name, url, kind, target, linear, cards, tasks, waiting
        case inRegistry = "in_registry", lastChange = "last_change"
    }
}

public struct LinearProject: Decodable, Equatable, Sendable {
    public var name: String?
    public var status: String?
    /// "onTrack", "atRisk" or "offTrack".
    public var health: String?
    public var target: String?
    public var milestone: Milestone?
    public var inProgress: [Issue]
    public var updated: String?

    public struct Milestone: Decodable, Equatable, Sendable {
        public var name: String?
        public var target: String?
        /// 0 to 1.
        public var progress: Double?
    }

    public struct Issue: Decodable, Equatable, Sendable {
        public var id: String?
        public var title: String?
        public var url: String?
        public var assignee: String?
        public var state: String?
    }

    enum CodingKeys: String, CodingKey {
        case name, status, health, target, milestone, updated
        case inProgress = "in_progress"
    }
}

public struct ProjectCard: Decodable, Equatable, Sendable {
    public var id: String
    public var title: String?
    public var status: String?
    public var updated: String?
}

public struct ProjectTask: Decodable, Equatable, Sendable {
    public var id: String
    /// The Linear issue id the task builds.
    public var linear: String?
    public var title: String?
    public var state: String?
    public var updated: String?
}

public struct ProjectWaiting: Decodable, Equatable, Sendable {
    public var person: String?
    public var what: String?
    public var card: String?
    public var since: String?
}

// MARK: Rules

/// The Projects view's rules: which projects show, what each row says, and when the Linear
/// copy counts as stale.
public enum ProjectRules {
    /// The board refreshes its Linear copy every 15 minutes, so twice that is stale.
    public static let staleAfter = 30 * 60
    /// How many in-progress items a row names.
    public static let rowItems = 3
    /// The key of the row for what matched no project.
    public static let otherKey = "other"

    /// Linear statuses that mean the project is over.
    static let finished: Set<String> = ["completed", "canceled", "cancelled"]

    /// Open projects in the board's order (listed first, projects before initiatives, by name),
    /// then Other when anything matched no project.
    public static func rows(_ summary: ProjectsSummary, now: Date) -> [ProjectRow] {
        var rows = summary.projects
            .filter { !finished.contains(($0.linear?.status ?? "").lowercased()) }
            .map { ProjectRow($0, now: now) }
        if let other = other(summary) { rows.append(ProjectRow(other, now: now)) }
        return rows
    }

    /// Everything that matched no project, as a project of its own, or nil when there is none.
    public static func other(_ summary: ProjectsSummary) -> ProjectSummary? {
        let o = summary.other
        guard !(o.cards.isEmpty && o.tasks.isEmpty && o.waiting.isEmpty) else { return nil }
        return ProjectSummary(key: otherKey, name: "Other", url: nil, kind: "other", inRegistry: false, target: nil, linear: nil,
                       cards: o.cards, tasks: o.tasks, waiting: o.waiting, lastChange: nil)
    }

    public static func project(_ key: String, in summary: ProjectsSummary) -> ProjectSummary? {
        key == otherKey ? other(summary) : summary.projects.first { $0.key == key }
    }

    /// "Linear data 3h old", with the failed refresh when there was one. Nil while fresh.
    public static func staleNote(_ f: ProjectsSummary.Freshness) -> String? {
        let failed = f.error.map { " The last refresh failed: \($0)" } ?? ""
        guard let age = f.ageSeconds else {
            return "No Linear data yet." + failed
        }
        guard age > staleAfter || f.error != nil else { return nil }
        return "Linear data \(duration(age)) old." + failed
    }

    /// "40m", "3h", "2d".
    public static func duration(_ seconds: Int) -> String {
        if seconds < 3600 { return "\(max(1, seconds / 60))m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }

    /// "On track", "At risk" or "Off track".
    public static func healthText(_ health: String?) -> String? {
        switch health {
        case "onTrack": "On track"
        case "atRisk": "At risk"
        case "offTrack": "Off track"
        default: health
        }
    }

    public static func healthTone(_ health: String?) -> Chip.Tone {
        switch health {
        case "onTrack": .green
        case "atRisk": .orange
        case "offTrack": .red
        default: .plain
        }
    }

    /// A Linear issue id's page: from the issue itself when Linear gave one, else for the
    /// teams in `LinearLinks`, as card text links them.
    static func issueURL(_ id: String?, in project: ProjectSummary) -> String? {
        guard let id else { return nil }
        if let url = project.linear?.inProgress.first(where: { $0.id == id })?.url { return url }
        return Markdown.linearIssueURL(id)
    }
}

/// One row of the Projects view.
public struct ProjectRow: Hashable, Sendable {
    public var key: String
    public var name: String
    /// "Initiative" for an initiative, nil for a project.
    public var kindLabel: String?
    public var status: String?
    public var health: Chip?
    /// "Target Dec 19".
    public var target: String?
    public var milestone: String?
    /// 0 to 1, with the milestone.
    public var progress: Double?
    public var cardCount: Int
    public var taskCount: Int
    public var issueCount: Int
    /// The first few in-progress items: issues, then tasks, then cards.
    public var items: [String]
    /// "Robin: Signed order form".
    public var waiting: [String]
    /// "3h ago".
    public var lastChange: String?

    public init(_ p: ProjectSummary, now: Date) {
        key = p.key
        name = p.name
        kindLabel = p.kind == "initiative" ? "Initiative" : nil
        status = p.linear?.status
        health = ProjectRules.healthText(p.linear?.health).map { Chip($0, ProjectRules.healthTone(p.linear?.health)) }
        let t = p.linear?.target ?? p.target
        target = t.map { "Target " + TimeText.shortDate($0, zone: TimeZone(identifier: "UTC")!) }
        milestone = p.linear?.milestone?.name
        progress = p.linear?.milestone?.progress
        let issues = p.linear?.inProgress ?? []
        cardCount = p.cards.count
        taskCount = p.tasks.count
        issueCount = issues.count
        let names = issues.compactMap(\.title) + p.tasks.compactMap(\.title) + p.cards.compactMap(\.title)
        var seen = Set<String>()
        items = Array(names.filter { seen.insert($0).inserted }.prefix(ProjectRules.rowItems))
        waiting = p.waiting.map { [$0.person, $0.what].compactMap { $0 }.joined(separator: ": ") }
        lastChange = p.lastChange.map { TimeText.ago($0, now: now) }
    }

    /// "4 cards · 1 task · 1 issue", leaving out what is zero.
    public var counts: String {
        func n(_ count: Int, _ word: String) -> String? { count == 0 ? nil : "\(count) \(word)\(count == 1 ? "" : "s")" }
        let parts = [n(cardCount, "card"), n(taskCount, "task"), n(issueCount, "issue")].compactMap { $0 }
        return parts.isEmpty ? "Nothing open" : parts.joined(separator: " · ")
    }
}

/// A project's detail: everything in it, in the order the keyboard walks it.
public struct ProjectDetail: Equatable, Sendable {
    public enum Target: Hashable, Sendable {
        case card(String)
        case waiting(WaitingKey)
        case url(String)
    }

    public struct Item: Hashable, Sendable {
        public enum Kind: String, Sendable { case issue = "Linear issues in progress", task = "Tasks", card = "Cards", waiting = "Waiting on people" }
        public var kind: Kind
        public var title: String
        /// The issue or task id, the card's status, or who it waits on and since when.
        public var detail: String?
        public var target: Target?
    }

    public var row: ProjectRow
    public var url: String?
    public var items: [Item]
    public var staleNote: String?

    public init(_ p: ProjectSummary, freshness: ProjectsSummary.Freshness, now: Date) {
        row = ProjectRow(p, now: now)
        url = p.url
        staleNote = p.key == ProjectRules.otherKey ? nil : ProjectRules.staleNote(freshness)
        var items: [Item] = []
        for i in p.linear?.inProgress ?? [] {
            items.append(Item(kind: .issue, title: i.title ?? i.id ?? "Issue",
                              detail: [i.id, i.state, i.assignee].compactMap { $0 }.joined(separator: " · "),
                              target: i.url.map(Target.url)))
        }
        for t in p.tasks {
            items.append(Item(kind: .task, title: t.title ?? t.id,
                              detail: [t.linear, t.state?.replacingOccurrences(of: "_", with: " ")].compactMap { $0 }.joined(separator: " · "),
                              target: ProjectRules.issueURL(t.linear, in: p).map(Target.url)))
        }
        for c in p.cards {
            items.append(Item(kind: .card, title: c.title ?? c.id, detail: c.status, target: .card(c.id)))
        }
        for w in p.waiting {
            let since = TimeText.daysSince(w.since, now: now).map { $0 == 0 ? "since today" : "\($0)d" }
            items.append(Item(kind: .waiting, title: w.what ?? "", detail: [w.person, since].compactMap { $0 }.joined(separator: " · "),
                              target: w.person.flatMap { person in w.what.map { .waiting(WaitingKey(person: person, what: $0)) } }))
        }
        self.items = items
    }
}
