/// Everything `GET /api/chat` returns: the last 200 messages, oldest first.
public typealias ChatLog = Record<ChatLogFields>
public struct ChatLogFields: RecordFields {
    public var messages: [ChatMessage]
    /// Messages left out because they could not be read, in words. Not sent by the server.
    public var skipped: [String] = []
    public enum CodingKeys: String, CodingKey, CaseIterable { case messages }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var skipped: [String] = []
        messages = try LossyList.decode(ChatMessage.self, from: c, forKey: .messages, label: "chat message", skipped: &skipped) ?? []
        self.skipped = skipped
    }
}

public enum ChatAuthor: String, Sendable, Hashable, CaseIterable {
    case user, chloe
}

public typealias ChatMessage = Record<ChatMessageFields>
public struct ChatMessageFields: RecordFields {
    public var id: String
    public var at: String
    public var from: OpenEnum<ChatAuthor>
    public var text: String
    /// Paths on the board's Mac. The app shows them through `GET /api/upload?p=`.
    public var files: [String]?
    public enum CodingKeys: String, CodingKey, CaseIterable { case id, at, from, text, files }
}

/// The chat as the app keeps it. The server serves only the last 200 messages, so the app keeps
/// the older ones it already holds in front of them: a new message never drops one off the top
/// of the log the user is reading.
public enum ChatHistory {
    public static func merge(_ kept: [ChatMessage], _ served: [ChatMessage]) -> [ChatMessage] {
        guard let first = served.first, let i = kept.firstIndex(where: { $0.id == first.id }) else { return served }
        return Array(kept[..<i]) + served
    }
}
