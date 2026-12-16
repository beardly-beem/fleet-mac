import Foundation
@testable import FleetModel

/// Small boards built from JSON, the way the server serves them.
enum BoardSamples {
    static func card(_ id: String, status: String = "open", title: String? = nil, extra: String = "") -> String {
        #"{"id": "\#(id)", "title": "\#(title ?? id)", "source": "other", "created": "2026-12-07T10:00:00Z", "status": "\#(status)"\#(extra)}"#
    }

    static func board(_ cards: [String], watcher: String? = "2026-12-07T12:00:00Z") -> BoardSnapshot {
        let run = watcher.map { "\"\($0)\"" } ?? "null"
        let json = #"{"cards": [\#(cards.joined(separator: ","))], "now": "2026-12-07T12:00:00Z", "watcher_last_run": \#(run), "replying": {}}"#
        return try! JSONDecoder().decode(BoardSnapshot.self, from: Data(json.utf8))
    }

    static func chat(_ messages: [(id: String, from: String)]) -> [ChatMessage] {
        messages.map {
            let json = #"{"id": "\#($0.id)", "at": "2026-12-07T11:00:00Z", "from": "\#($0.from)", "text": "hi"}"#
            return try! JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        }
    }

    static let noon = try! Date("2026-12-07T12:00:00Z", strategy: .iso8601)
}
