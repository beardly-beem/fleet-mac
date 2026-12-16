import Foundation

/// A link into the app: chloe://card/<id>, chloe://chat or chloe://board. Notifications, the
/// menu bar, the quick command and links from other apps all open the native board this way.
public enum AppLink: Hashable, Sendable {
    case board
    case card(String)
    case chat

    public static let scheme = "chloe"

    public init(_ target: BoardTarget?) {
        switch target {
        case .card(let id): self = .card(id)
        case .chat: self = .chat
        case nil: self = .board
        }
    }

    /// Nil for any link that is not the app's own.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host()?.lowercased() {
        case "board": self = .board
        case "chat": self = .chat
        case "card":
            guard parts.count == 1, let id = parts.first?.removingPercentEncoding, !id.isEmpty else { return nil }
            self = .card(id)
        default: return nil
        }
    }

    public var url: URL {
        switch self {
        case .board: URL(string: "chloe://board")!
        case .chat: URL(string: "chloe://chat")!
        case .card(let id):
            URL(string: "chloe://card/" + (id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? id))!
        }
    }

    /// What the board opens. Nil brings the board forward as it is.
    public var target: BoardTarget? {
        switch self {
        case .board: nil
        case .card(let id): .card(id)
        case .chat: .chat
        }
    }
}
