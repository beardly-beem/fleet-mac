import Foundation

/// Where the user is on the board, as Back and Forward bring it back: the view, the selected
/// item, how far the detail is scrolled and whether the Tell panel is open.
public struct NavPlace: Equatable, Sendable {
    public var view: BoardView
    public var selection: Selection?
    public var scroll: Double
    public var tellChloe: Bool

    public init(view: BoardView, selection: Selection?, scroll: Double, tellChloe: Bool) {
        self.view = view
        self.selection = selection
        self.scroll = scroll
        self.tellChloe = tellChloe
    }
}

/// Back and Forward, as in Safari or Finder. Each place is saved as the user leaves it, so going
/// back finds it as he left it. A new visit drops the places ahead.
public struct NavHistory<Place: Equatable & Sendable>: Sendable {
    private var places: [Place] = []
    private var index = 0
    public static var limit: Int { 100 }

    public init() {}

    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index + 1 < places.count }

    /// The user went from `current` to `next`.
    public mutating func visit(from current: Place, to next: Place) {
        guard current != next else { return }
        if places.isEmpty { places = [current] } else { places[index] = current }
        places.removeSubrange((index + 1)...)
        places.append(next)
        if places.count > Self.limit { places.removeFirst(places.count - Self.limit) }
        index = places.count - 1
    }

    /// The place before, with `current` kept for Forward. Nil when there is none.
    public mutating func back(from current: Place) -> Place? {
        guard canGoBack else { return nil }
        places[index] = current
        index -= 1
        return places[index]
    }

    /// The place after, with `current` kept for Back. Nil when there is none.
    public mutating func forward(from current: Place) -> Place? {
        guard canGoForward else { return nil }
        places[index] = current
        index += 1
        return places[index]
    }
}
