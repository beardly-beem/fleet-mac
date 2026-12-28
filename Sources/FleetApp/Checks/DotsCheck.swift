import AppKit
import FleetModel
import FleetUI
import Observation
import SwiftUI

/// The agent's working dots, far off every screen in a window that is not key while another
/// window has the keyboard (or none does): they keep drawing new frames and the picture changes, and once
/// they hide no more frames are drawn.
@MainActor
struct DotsCheck {
    @Observable final class Shown { var on = true }

    struct Harness: View {
        let shown: Shown
        var body: some View {
            ZStack {
                Color(white: 0.16)
                if shown.on { ReplyStateView(.chloeHasIt) }
            }
            .frame(width: 60, height: 30)
        }
    }

    func run(into report: inout CheckReport) async throws {
        let shown = Shown()
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 60, height: 30), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: Harness(shown: shown))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        let keyHolder = NSWindow(contentRect: NSRect(x: -31_000, y: -31_000, width: 100, height: 100), styleMask: [.titled],
                                 backing: .buffered, defer: false)
        keyHolder.isReleasedWhenClosed = false
        keyHolder.makeKeyAndOrderFront(nil)
        defer { keyHolder.orderOut(nil) }
        try? await waitUntil("another window is key", timeout: .seconds(1)) { keyHolder.isKeyWindow }
        let keyElsewhere = keyHolder.isKeyWindow

        try await Task.sleep(for: .milliseconds(200))
        let start = WorkingDots.framesDrawn
        var pictures: Set<Data> = []
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(100))
            if let data = try Snapshot.image(window).dataProvider?.data as Data? { pictures.insert(data) }
        }
        let running = WorkingDots.framesDrawn - start
        report.expect(!window.isKeyWindow && running > 20 && pictures.count > 2, "the dots pulse when the window is not key",
                      "\(running) frames in 0.6 s and \(pictures.count) different pictures out of 6" + (keyElsewhere ? ", while another window had the keyboard" : ", with no key window at all"))

        shown.on = false
        try await Task.sleep(for: .milliseconds(150))
        let hidden = WorkingDots.framesDrawn
        try await Task.sleep(for: .milliseconds(500))
        report.expect(WorkingDots.framesDrawn == hidden, "the dots stop when they hide",
                      "\(WorkingDots.framesDrawn - hidden) frames in the 0.5 s after the dots left")
    }
}
