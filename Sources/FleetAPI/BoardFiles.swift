import Foundation

/// The files on the board's Mac whose changes mean the board has something new: the cards
/// folder, the board's own state file, the chat log and the quest file.
public enum BoardFiles {
    /// Folders to watch, relative to the folder the board server serves from.
    public static let folders = ["out/cards", "out/board", "state"]

    /// FSEvents reports resolved paths (/private/var for /var), so this matches on the tail.
    public static func meansRefetch(_ path: String) -> Bool {
        path.contains("/out/cards/")
            || path.hasSuffix("/out/board/chat.jsonl")
            || path.hasSuffix("/out/board/attack.json")
            || path.hasSuffix("/state/board.json")
    }
}
