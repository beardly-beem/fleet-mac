import Foundation
import Testing
@testable import FleetUI

struct DotPulseTests {
    private func near(_ a: DotPulse.Pose, _ opacity: Double, _ lift: Double) -> Bool {
        abs(a.opacity - opacity) < 0.001 && abs(a.lift - lift) < 0.001
    }

    @Test func eachDotRisesInTurnLikeTheWebBoard() {
        // At rest at the start of the cycle, highest at 30%, back down by 60%.
        #expect(near(DotPulse.pose(dot: 0, at: 0), 0.25, 0))
        #expect(near(DotPulse.pose(dot: 0, at: 0.36), 1, 3))
        #expect(near(DotPulse.pose(dot: 0, at: 0.9), 0.25, 0))
        // The second and third dots peak 0.15 and 0.3 seconds later.
        #expect(near(DotPulse.pose(dot: 1, at: 0.51), 1, 3))
        #expect(near(DotPulse.pose(dot: 2, at: 0.66), 1, 3))
        #expect(DotPulse.pose(dot: 2, at: 0.36).lift < 2)
        // The cycle repeats every 1.2 seconds, and works before the clock's zero.
        #expect(near(DotPulse.pose(dot: 1, at: 0.51 + 12), 1, 3))
        #expect(near(DotPulse.pose(dot: 0, at: -0.84), 1, 3))
    }
}
