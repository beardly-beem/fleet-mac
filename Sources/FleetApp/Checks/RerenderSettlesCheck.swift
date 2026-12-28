import AppKit
import FleetModel
import FleetUI
import Foundation

/// A card re-render settles: after a Tell panel note and the agent's reply, and after a choice, the
/// long card's text runs are updated a bounded number of times and their text is replaced only
/// when it changed. The text view once replaced its text on every update, which made SwiftUI lay
/// it out again and update it again, and the window froze at 100% CPU.
@MainActor
struct RerenderSettlesCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        let id = "settle-long"
        try rig.sandbox.dropCard(id: id, title: "Three drafts with long notes", extra: [
            "background": Self.long, "found": Self.long, "recommendation": Self.long,
            "choices": ["Send all three", "Hold"], "effort": "focus",
        ])
        await rig.feed.refresh()
        try await waitUntil("the long card") { model.lists?.card(id) != nil }
        model.open(card: id)
        try await settle(rig)

        func measure(_ what: String, _ change: () async throws -> Void) async throws -> (updates: Int, sets: Int) {
            try await settle(rig)
            let (u0, s0) = (TextRunUpdates.count, TextRunUpdates.textSets)
            try await change()
            try await settle(rig)
            return (TextRunUpdates.count - u0, TextRunUpdates.textSets - s0)
        }
        let idle = try await measure("nothing") {}
        let note = try await measure("a note and a reply") {
            model.actions.setText("Check the second draft's To line.", for: .card(id))
            await model.actions.sendMessage(.card(id), toCard: id)
            try rig.sandbox.dropCard(id: id, title: "Three drafts with long notes", extra: [
                "background": Self.long, "found": Self.long, "recommendation": Self.long,
                "choices": ["Send all three", "Hold"], "effort": "focus",
                "reply": "\(AgentName.current) here. The second draft's To line is fixed, see **the draft** above and ENG-1234.",
            ])
            await rig.feed.refresh()
        }
        let choice = try await measure("a choice") {
            _ = model.perform(.choose(2))
            try await waitUntil("the choice") { model.lists?.card(id)?.choice == "Hold" }
        }
        // A zoom must replace every run's text once (the size is in its redraw key), then settle.
        let zoom = try await measure("a zoom step") { _ = model.perform(.textBigger) }
        let afterZoom = try await measure("nothing after the zoom") {}
        let unzoom = try await measure("back to the default size") { _ = model.perform(.textDefault) }
        // Three text runs on the card (background, found, recommendation) plus the Tell panel log.
        let bounded = { (m: (updates: Int, sets: Int)) in m.updates <= 60 && m.sets <= 12 }
        report.expect(idle.updates == 0 && idle.sets == 0 && bounded(note) && bounded(choice),
                      "a long card's re-render settles after a Tell \(AgentName.midSentence) reply and after a choice",
                      "idle: \(idle.updates) updates. Note and reply: \(note.updates) text run updates, \(note.sets) text replaced. "
                      + "Choice: \(choice.updates) updates, \(choice.sets) replaced")
        // A zoom replaces the text of every run on the card once, all of them since the detail
        // is no longer lazy (16 on the long card), and nothing more.
        let once = { (m: (updates: Int, sets: Int)) in m.sets > 0 && m.sets == m.updates && m.updates <= 40 }
        report.expect(once(zoom) && afterZoom.updates == 0 && once(unzoom),
                      "a zoom step redraws the text once and settles",
                      "zoom: \(zoom.updates) updates, \(zoom.sets) text replaced; then idle \(afterZoom.updates) updates; back: \(unzoom.updates) updates, \(unzoom.sets) replaced")
    }

    /// Draws until two passes in a row update no text run, or gives up after 2 seconds.
    private func settle(_ rig: NativeRig) async throws {
        var quiet = 0
        for _ in 0..<40 where quiet < 3 {
            let before = TextRunUpdates.count
            rig.render()
            try await Task.sleep(for: .milliseconds(50))
            quiet = TextRunUpdates.count == before ? quiet + 1 : 0
        }
    }

    /// Long Markdown like the card that froze the app: paragraphs, lists, bold, code spans and
    /// blocks, links and a card id.
    static let long: String = (1...4).map { n in
        """
        **Draft \(n), to the partner team:** the export lands in the shared folder each Monday at 9am. Ask them to confirm the `owner_email` column and the [field guide](https://example.com/guide-\(n)).

        - **To:** ops-\(n)@example.com, with the account lead on Cc
        - **Subject:** Weekly export, week \(n)
        - See settle-long and ABC-12\(n) for the history.

        ```
        export --week \(n) --to shared/exports
        ```

        A closing paragraph that wraps across a couple of lines in the detail column, so the text view measures more than one line for each block.
        """
    }.joined(separator: "\n\n")
}
