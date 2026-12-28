import CoreGraphics

/// Keeps a message log on its newest message. A log at its end stays there while messages,
/// the agent's dots and its replies arrive, or the box below it grows. Once the user scrolls up, the
/// log stays where he put it until he scrolls back to the end.
struct ScrollPin: Equatable {
    struct Geometry: Equatable {
        /// Where the visible part ends, and where the content ends, in content points.
        var visibleEnd: CGFloat
        var contentEnd: CGFloat
        var visibleHeight: CGFloat

        var atEnd: Bool { visibleEnd >= contentEnd - 2 }
    }

    private(set) var pinned = true
    /// A change of content or frame came while pinned, in this turn of the run loop. SwiftUI can
    /// move the visible part in a separate step of the same layout, which is not the user scrolling.
    private(set) var settling = false
    /// Near the end counts as at the end, so the log settling a few points off it while a
    /// message lays out never reads as the user scrolling away.
    static let nearEnd: CGFloat = 80

    /// Takes the log's new geometry. Returns true when the log must go back to its end: its
    /// content or its frame changed while it was pinned, or a move while settling left the end.
    /// Any other move is the user scrolling: away from the end unpins the log, back to it pins it again.
    ///
    /// While the user is scrolling (`byUser`), the log never moves on its own: any move up lets it go
    /// at once, and reaching the end holds it again.
    mutating func update(from old: Geometry, to new: Geometry, byUser: Bool = false) -> Bool {
        if byUser {
            settling = false
            if new.visibleEnd < old.visibleEnd - 0.5 { pinned = false } else if new.atEnd { pinned = true }
            return false
        }
        if new.contentEnd != old.contentEnd || new.visibleHeight != old.visibleHeight {
            settling = pinned
            return pinned && !new.atEnd
        }
        if settling { return !new.atEnd }
        pinned = new.visibleEnd >= new.contentEnd - Self.nearEnd
        return false
    }

    /// The layout that brought the change is over. The caller says so on the next turn of the run loop.
    mutating func settled() { settling = false }
}
