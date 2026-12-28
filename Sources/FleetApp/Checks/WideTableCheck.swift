import AppKit
import FleetModel
import FleetUI
import Foundation

/// A long card with a wide Markdown table, the kind open when the app quit on Dec 8: AppKit
/// gave up after more constraint passes than the window has views. The Tell panel's width fed back
/// into layout twice. A width saved mid-layout became the panel's new ideal, which re-lays out
/// every split pane, and its width on screen made every column lay out again. Neither may mark
/// the panes' constraints again, and the card settles at every window and panel width, after a
/// switch to another card and back, and while the agent's replies land.
///
/// `CHLOE_CARD_FILE=<card.json>` runs it on a real card instead of the built-in one.
@MainActor
struct WideTableCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model, window = rig.native.window
        let id = "wide-table"
        var card = Self.card
        if let path = ProcessInfo.processInfo.environment["CHLOE_CARD_FILE"] {
            card = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any] ?? card
        }
        let title = card["title"] as? String ?? "Wide table"
        try rig.sandbox.dropCard(id: id, title: title, extra: card)
        await rig.feed.refresh()
        try await waitUntil("the wide card") { model.lists?.card(id) != nil }
        window.setContentSize(NSSize(width: 1700, height: 900))
        model.open(card: id)
        model.showInspector = true
        try await settle(rig)

        // The hosting views whose constraints are waiting for another pass.
        let frameView = window.contentView!.superview!
        func dirty() -> [String] {
            LayoutCheck.views(in: frameView) { $0.needsUpdateConstraints }.map { "\(type(of: $0))" }
        }
        let idle = dirty().count

        // A width saved while the panel is open, as the drag hook saves one when the mouse is
        // down during a layout pass. It takes effect at the next open, so nothing lays out.
        let open = model.tellChloeWidth
        var afterSave = 0
        for width in [300.0, 420, 280] {
            model.tellChloeWidth = width
            frameView.layoutSubtreeIfNeeded()
            afterSave = max(afterSave, dirty().count)
        }
        model.tellChloeWidth = open
        report.expect(afterSave <= idle, "a Tell \(AgentName.midSentence) width saved while it is open lays nothing out again",
                      "\(afterSave) views marked for another constraint pass, \(idle) when idle")

        // The Tell panel's width as laid out, which the title bar pill follows. Only the pill and the
        // detail column it sits on may update, never the sidebar, the list or the Tell panel itself.
        var columns: Set<String> = []
        for width in [300.0, 280] {
            model.inspectorWidth = width
            frameView.layoutSubtreeIfNeeded()
            columns.formUnion(dirty().filter { $0.contains("SidebarStyleContext") || $0.contains("InspectorStyleContext") || $0.contains("HeaderForSection") })
            rig.render()
        }
        report.expect(columns.isEmpty, "Tell \(AgentName.midSentence)'s width on screen moves only the title bar pill",
                      columns.isEmpty ? "no sidebar, list or Tell \(AgentName.midSentence) pane marked" : "marked: \(columns.sorted().joined(separator: ", "))")

        var worst = (passes: 0, what: "")
        var thread = card["thread"] as? [[String: Any]] ?? []
        for shown in [true, false] {
            model.showInspector = shown
            for width in [900.0, 1280, 1920] {
                for panel in shown ? [260.0, 320, 520] : [320] {
                    model.tellChloeWidth = panel
                    window.setContentSize(NSSize(width: width, height: 1000))
                    var passes = try await settle(rig)
                    model.open(card: "fx-slack-thread")
                    passes += try await settle(rig)
                    model.open(card: id)
                    passes += try await settle(rig)
                    thread.append(["at": "2026-12-08T22:19:24Z", "text": "Running now.\n- **one:** a line\n- **two:** another line that wraps across the panel"])
                    card["thread"] = thread
                    try rig.sandbox.dropCard(id: id, title: title, extra: card)
                    await rig.feed.refresh()
                    passes += try await settle(rig)
                    if passes > worst.passes { worst = (passes, "window \(Int(width)), Tell \(AgentName.midSentence) \(shown ? "\(Int(panel))" : "closed")") }
                }
            }
        }
        report.expect(worst.passes < 12, "the wide card settles at every window and Tell \(AgentName.midSentence) width, through a card switch and a reply",
                      "at most \(worst.passes) extra passes over four steps (\(worst.what))")
    }

    /// Draws until the detail's height and the Tell panel's width stop changing, for 3 passes in a
    /// row. Returns the passes before that.
    @discardableResult
    private func settle(_ rig: NativeRig) async throws -> Int {
        var quiet = 0, passes = 0
        var last = (rig.model.detailHeight, rig.model.inspectorWidth)
        while quiet < 3 && passes < 60 {
            rig.render()
            try await Task.sleep(for: .milliseconds(40))
            passes += 1
            let now = (rig.model.detailHeight, rig.model.inspectorWidth)
            quiet = now == last ? quiet + 1 : 0
            last = now
        }
        return passes - quiet
    }

    /// The shape of the card open at the crash: notes, then a 34-row table of 4 columns whose
    /// longest cells are far wider than the detail, then a few closing lines, in a project.
    static let card: [String: Any] = {
        let rows = (1...34).map { n in
            "| \(n <= 20 ? "First notes" : n <= 31 ? "Pass 1" : "Bugs") | Item \(n): "
                + String(repeating: "a longer description of the change ", count: n % 3 + 1)
                + "| \(n % 5 == 0 ? "**Open, paused**" : "Done") | \(String(format: "%07x", n * 7919)) (\(n % 4 == 0 ? "a note on what is left" : "checked")) |"
        }
        let table = (["| Where | Item | Status | Commit or note |", "|---|---|---|---|"] + rows).joined(separator: "\n")
        let notes = (1...5).map { "- **Note \($0):** a line that wraps across the detail, with a code `abc123\($0)` and a card id wide-table." }
        return [
            "title": "A full review with a wide table", "effort": "focus",
            "project": ["name": "A project with a long name for its chip", "url": "https://linear.app/example/project/long"],
            "background": "Every note since last week, checked against the commits.",
            "found": "**Where they landed**\n" + notes.joined(separator: "\n") + "\n\n**Every item**\n\n" + table
                + "\n\n**Open now, in order:** the scroll fix, then the resize, the bell and the clipping.",
            "recommendation": "Nothing to click.",
            "thread": [["at": "2026-12-08T22:18:37Z", "text": "Sent to the chief, who owns this card."]],
        ]
    }()
}
