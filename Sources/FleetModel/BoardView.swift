/// The eight views in the sidebar, in the board's order. The raw values are the web board's
/// view names, so a remembered view means the same thing in both.
public enum BoardView: String, CaseIterable, Codable, Sendable, Hashable {
    case quest = "now"
    case quick, focus
    case everything = "all"
    case snoozed, waiting, closed, chat, projects

    public var title: String {
        switch self {
        case .quest: "Quest log"
        case .quick: "Quick"
        case .focus: "Focus"
        case .everything: "Everything"
        case .snoozed: "Snoozed"
        case .waiting: "Waiting on people"
        case .closed: "Closed this week"
        case .chat: "Chat with \(AgentName.midSentence)"
        case .projects: "Projects"
        }
    }

    /// Its number key, 1 to 9.
    public var key: Int { Self.allCases.firstIndex(of: self)! + 1 }

    /// The three main views are big tiles with counts. The rest are quieter rows.
    public var isTile: Bool { [.quest, .quick, .focus].contains(self) }

    public init?(key: Int) {
        guard (1...Self.allCases.count).contains(key) else { return nil }
        self = Self.allCases[key - 1]
    }
}

/// What is selected: a card, a waiting item or the chat. A waiting item is known by its person
/// and what it is about, so a refetch that reorders the list keeps the same item selected.
public enum Selection: Hashable, Codable, Sendable {
    case card(String)
    case waiting(WaitingKey)
    case chat
    /// A project of the Projects view, by its key.
    case project(String)

    public var cardID: String? {
        if case .card(let id) = self { id } else { nil }
    }
}

public struct WaitingKey: Hashable, Codable, Sendable {
    public var person: String
    public var what: String

    public init(person: String, what: String) {
        self.person = person
        self.what = what
    }

    public init(_ item: WaitingItem) {
        self.init(person: item.person, what: item.what)
    }
}
