import Testing
@testable import FleetUI

struct ScrollPinTests {
    private func g(_ visibleEnd: Double, _ contentEnd: Double, _ height: Double = 700) -> ScrollPin.Geometry {
        ScrollPin.Geometry(visibleEnd: visibleEnd, contentEnd: contentEnd, visibleHeight: height)
    }

    @Test func aLogAtItsEndFollowsNewMessagesAndABoxThatGrows() {
        var pin = ScrollPin()
        let message = pin.update(from: g(1000, 1000), to: g(1000, 1100))
        let landed = pin.update(from: g(1000, 1100), to: g(1100, 1100))
        let boxGrew = pin.update(from: g(1100, 1100), to: g(1080, 1100, 680))
        // Already at the end after the change: nothing to do.
        let alreadyThere = pin.update(from: g(1100, 1100), to: g(1150, 1150))
        #expect(message && !landed && boxGrew && !alreadyThere)
    }

    @Test func scrolledUpStaysUntilBackAtTheEnd() {
        var pin = ScrollPin()
        _ = pin.update(from: g(1100, 1100), to: g(600, 1100))
        let whileUp = pin.update(from: g(600, 1100), to: g(600, 1300))
        #expect(!pin.pinned && !whileUp)
        _ = pin.update(from: g(600, 1300), to: g(1300, 1300))
        let back = pin.update(from: g(1300, 1300), to: g(1300, 1400))
        #expect(pin.pinned && back)
    }

    @Test func settlingNearTheEndKeepsItPinned() {
        var pin = ScrollPin()
        _ = pin.update(from: g(1100, 1100), to: g(1080, 1100))
        #expect(pin.pinned)
    }

    /// The composer grows, then SwiftUI moves the log up by the same amount in a step of its own.
    @Test func aMoveRightAfterAChangeGoesBackToTheEnd() {
        var pin = ScrollPin()
        _ = pin.update(from: g(1100, 1100), to: g(1100, 1100, 660))
        let caughtUp = pin.update(from: g(1100, 1100, 660), to: g(1060, 1100, 660))
        pin.settled()
        let thenUser = pin.update(from: g(1100, 1100, 660), to: g(1060, 1100, 660))
        #expect(caughtUp && !thenUser && pin.pinned)
    }

    /// The user scrolls up a few points, and a note arrives mid-scroll: the log stays with his finger.
    @Test func usersScrollUpLetsGoAtOnceAndANoteNeverPullsHimBack() {
        var pin = ScrollPin()
        let up = pin.update(from: g(1100, 1100), to: g(1094, 1100), byUser: true)
        let note = pin.update(from: g(1094, 1100), to: g(1094, 1200), byUser: true)
        #expect(!up && !note && !pin.pinned)
        let afterwards = pin.update(from: g(1094, 1200), to: g(1094, 1300))
        #expect(!afterwards)
        _ = pin.update(from: g(1094, 1300), to: g(1300, 1300), byUser: true)
        #expect(pin.pinned)
    }
}
