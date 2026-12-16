import Foundation

/// What the Stop button stops: Chloe's turn in her chat window, or a Tell Chloe note she does
/// not have yet. A note she has is with the events pane, which Stop never touches.
public enum StopTarget: Hashable, Sendable {
    case chat
    case note(cardID: String)

    /// Stop shows in place of Send while the chat shows Chloe's dots, or while a card's note
    /// shows Queued.
    public static func target(_ conversation: Conversation, cardID: String?, chat: [ChatMessage],
                              replying: [String: Bool]) -> StopTarget? {
        if conversation == .chat { return Conversation.chloeTyping(chat) ? .chat : nil }
        guard let cardID, ReplyState(cardID: cardID, replying: replying) == .queued else { return nil }
        return .note(cardID: cardID)
    }

    /// The board path that does it.
    public var path: String {
        switch self {
        case .chat: "/api/chat/stop"
        case .note(let id): "/api/cards/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)/reply/cancel"
        }
    }

    /// The line under the box after a stop the server took, or nil when there is nothing to say
    /// (a repeat press inside 3 seconds is ignored on purpose).
    public func line(for result: StopResult) -> String? {
        switch self {
        case .chat:
            if result.stopped == true { return "Stopped. Chloe got Esc in her chat window." }
            return result.repeated == true ? nil : "Chloe's chat window is not open, so there was nothing to stop."
        case .note:
            return "Note cancelled before Chloe had it."
        }
    }
}

/// The server's answer to a stop.
public struct StopResult: Decodable, Equatable, Sendable {
    public var ok: Bool
    public var stopped: Bool?
    public var repeated: Bool?
    public var cancelled: Int?

    enum CodingKeys: String, CodingKey { case ok, stopped, repeated = "repeat", cancelled }

    public init(ok: Bool, stopped: Bool? = nil, repeated: Bool? = nil, cancelled: Int? = nil) {
        self.ok = ok
        self.stopped = stopped
        self.repeated = repeated
        self.cancelled = cancelled
    }
}
