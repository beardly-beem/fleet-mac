/// A place the user writes to the agent: the chat, or the Tell panel box of a card or a waiting item.
/// Unsent text and files are kept per conversation.
public enum Conversation: Hashable, Sendable {
    case chat
    case card(String)
    /// Notes about a waiting item travel on its card, framed with what they are about.
    case waiting(WaitingKey)

    public static let notDeliveredInChat = "Saved. \(AgentName.current)'s chat window is not running, so \(AgentName.midSentence) sees it when it starts."
    public static let notDeliveredOnCard = "Saved. \(AgentName.current) gets it on the next watcher run."

    /// The conversation a selection writes to.
    public init?(_ selection: Selection?) {
        switch selection {
        case .card(let id): self = .card(id)
        case .waiting(let key): self = .waiting(key)
        case .chat: self = .chat
        case .project, nil: return nil
        }
    }

    public var placeholder: String {
        switch self {
        case .chat: "Ask \(AgentName.midSentence) anything. Paste a screenshot if it helps."
        case .card: "A correction, a question, or what to change on this card"
        case .waiting(let key): "A nudge, a correction, or what changed with \(key.person)"
        }
    }

    /// The text that goes to the card, as the web board frames a note about a waiting item.
    public func framed(_ text: String) -> String {
        guard case .waiting(let key) = self else { return text }
        return "About the waiting item \"\(key.what)\" (waiting on \(key.person)):\n\n\(text)"
    }

    /// Whether the agent shows as typing in the chat: the user wrote last.
    public static func chloeTyping(_ chat: [ChatMessage]) -> Bool {
        chat.last?.from == .known(.user)
    }
}
