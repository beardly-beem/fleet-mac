import AppKit
import FleetModel
import FleetUI
import Foundation

/// A card's Activity: a card with board log lines shows an "Activity" header with its count,
/// folded, and its lines (newest first, without the user's own notes) only once it is
/// unfolded. A click on the header folds and unfolds it, and it stays unfolded on the next card.
@MainActor
struct ActivityCheck {
    static let cardID = "fx-activity"

    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model, window = rig.native.window
        let log: [[String: String]] = [
            ["at": "2026-12-10T16:47:26Z", "what": "The user chose: Draft it from the notes"],
            ["at": "2026-12-10T16:50:00Z", "what": "User: a note that belongs to Tell \(AgentName.midSentence)"],
            ["at": "2026-12-10T17:02:10Z", "what": "edited"],
        ]
        _ = try rig.sandbox.dropCard(id: Self.cardID, title: "A card with activity", extra: ["background": "Some background."])
        try rig.setLog(Self.cardID, log)
        await rig.feed.refresh()
        try await waitUntil("the card on the board") { model.lists?.card(Self.cardID) != nil }
        model.show(.everything)
        model.open(card: Self.cardID)
        // The Tell panel shows the user's note, so it is closed and only the card is read.
        model.showInspector = false
        func settle() async throws { for _ in 0..<10 { try await Task.sleep(for: .milliseconds(20)); rig.render() } }
        try await settle()

        let chose = "The user chose: Draft it from the notes"
        let note = "a note that belongs to Tell \(AgentName.midSentence)"
        if let dir = ProcessInfo.processInfo.environment["CHLOE_SHOTS_DIR"] {
            try Snapshot.write(try Snapshot.image(window), to: URL(fileURLWithPath: dir).appending(path: "activity-folded.png"))
        }
        let folded = Self.lines(in: window)
        report.expect(!model.activityOpen && folded["edited"] == nil && folded[chose] == nil,
                      "a card with activity opens with its Activity folded", "no line on screen, folded: \(!model.activityOpen)")

        // Where the header sits: unfold as the header does, and take the row just above the first line.
        model.activityOpen = true
        try await settle()
        let shown = Self.lines(in: window)
        guard let newest = shown["edited"], let older = shown[chose] else {
            report.fail("the header shows the lines", "lines on screen: \(shown.keys.sorted())")
            return
        }
        report.expect(newest.minY > older.minY && shown.keys.allSatisfy { !$0.contains(note) },
                      "unfolded, it lists the lines newest first, without the user's notes",
                      "edited above the choice: \(newest.minY > older.minY), the user's note left out: \(shown.keys.allSatisfy { !$0.contains(note) })")
        let header = NSPoint(x: newest.minX + 40, y: newest.maxY + 18)
        if let dir = ProcessInfo.processInfo.environment["CHLOE_SHOTS_DIR"] {
            try Snapshot.write(try Snapshot.image(window), to: URL(fileURLWithPath: dir).appending(path: "activity-open.png"))
        }

        click(header, in: window)
        try await settle()
        let afterFold = Self.lines(in: window)
        click(header, in: window)
        try await settle()
        let afterOpen = Self.lines(in: window)
        report.expect(afterFold["edited"] == nil && afterOpen["edited"] != nil && model.activityOpen,
                      "a click on the header folds it, and another unfolds it",
                      "lines after the first click: \(afterFold.count), after the second: \(afterOpen.count)")

        model.open(card: "fx-slack-thread")
        try await settle()
        model.open(card: Self.cardID)
        try await settle()
        report.expect(Self.lines(in: window)["edited"] != nil, "it stays unfolded when another card opens and the user comes back",
                      "open: \(model.activityOpen)")
    }

    /// A mouse click at a point in the window. The mouse up waits in the queue, so the button's
    /// tracking loop that the mouse down starts ends.
    private func click(_ at: NSPoint, in window: NSWindow) {
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        if let up = event(.leftMouseUp), let down = event(.leftMouseDown) {
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(down)
        }
    }

    /// Each text the window's SwiftUI views show, with its frame in the window.
    private static func lines(in window: NSWindow) -> [String: NSRect] {
        var out: [String: NSRect] = [:]
        func walk(_ e: NSAccessibilityProtocol, _ depth: Int) {
            guard depth < 60 else { return }
            for s in [e.accessibilityLabel(), e.accessibilityValue() as? String] {
                if let s, !s.isEmpty { out[s] = window.convertFromScreen(e.accessibilityFrame()) }
            }
            for c in e.accessibilityChildren() ?? [] { if let c = c as? NSAccessibilityProtocol { walk(c, depth + 1) } }
        }
        for host in LayoutCheck.views(in: window.contentView!, where: { String(describing: type(of: $0)).contains("Hosting") }) { walk(host, 0) }
        return out
    }
}
