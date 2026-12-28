import SwiftUI

extension View {
    /// Keeps a scrolling message log on its newest message by the rules of `ScrollPin`.
    func pinnedToEnd(_ name: String) -> some View { pinnedToEnd(name, key: 0) }

    /// The same, for a log that shows one of several conversations. A new `key` (another card)
    /// is a new log: a fresh scroll view that opens at its end, pinned, wherever the last one was.
    func pinnedToEnd<Key: Hashable>(_ name: String, key: Key) -> some View {
        modifier(PinnedToEnd(name: name, key: key))
    }
}

private struct PinnedToEnd<Key: Hashable>: ViewModifier {
    /// Which log, for the scroll log.
    let name: String
    let key: Key
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var pin = ScrollPin()
    /// The user's finger or wheel is moving the log, or it is still gliding from his flick.
    @State private var userScrolling = false

    func body(content: Content) -> some View {
        content
            // Moving the old scroll view to the new log's end leaves it past the end for a frame,
            // and the bounce back reads as the user scrolling away. A fresh one starts at the end.
            .id(key)
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom)
            .onScrollGeometryChange(for: ScrollPin.Geometry.self) {
                ScrollPin.Geometry(visibleEnd: $0.visibleRect.maxY, contentEnd: $0.contentSize.height + $0.contentInsets.bottom,
                                   visibleHeight: $0.containerSize.height)
            } action: { old, new in
                // Straight to the end, never animated, so nothing slides while a message arrives.
                let moved = Double(new.visibleEnd - old.visibleEnd)
                if !userScrolling, abs(moved) > ScrollLog.jump {
                    ScrollLog.log.notice("\(name, privacy: .public): moved \(Int(moved)) pt without the user, content \(Int(old.contentEnd)) to \(Int(new.contentEnd)), \(Int(new.contentEnd - new.visibleEnd)) pt above the end, pinned \(pin.pinned)")
                }
                if pin.update(from: old, to: new, byUser: userScrolling) {
                    ScrollLog.log.notice("\(name, privacy: .public): to the end, \(Int(new.contentEnd - new.visibleEnd)) pt away, content \(Int(old.contentEnd)) to \(Int(new.contentEnd))")
                    withTransaction(\.disablesAnimations, true) { position.scrollTo(edge: .bottom) }
                }
                if pin.settling { Task { @MainActor in pin.settled() } }
            }
            .onScrollPhaseChange { _, phase in
                ScrollLog.log.debug("\(name, privacy: .public): phase \(String(describing: phase), privacy: .public)")
                userScrolling = [.tracking, .interacting, .decelerating].contains(phase)
            }
            .onAppear { ScrollLog.log.notice("\(name, privacy: .public): new scroll view, at the end") }
            .onChange(of: key) {
                pin = ScrollPin()
                position = ScrollPosition(edge: .bottom)
            }
    }
}
