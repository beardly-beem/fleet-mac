import AppKit
import FleetModel
import FleetUI
import Foundation

/// A card rewritten while it is open: its single `draft` becomes `drafts` with one threaded
/// Slack reply, and its "found" gains a fenced code block. On 2026-12-08 that froze the app in
/// SwiftUI's lazy stack (LazyLayoutViewCache.updateItemPhases) at 99% CPU. The rewrite must
/// settle like any other re-render. A main thread that stops answering for 4 seconds fails the
/// check at once, since a frozen check would never report.
@MainActor
struct CardRewriteCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        let stop = HangTrip(after: 4, what: "a card rewritten while open")
        defer { stop.cancel() }

        // Each case at the top of the card, half way down and at the bottom (where the draft is):
        // a lazy stack lays out the rows near the visible part, so where the user is scrolled matters.
        for (base, before, after) in Self.cases() {
          for height in [820.0, 1100] {
          rig.native.window.setContentSize(NSSize(width: 1280, height: height))
          for place in ["top", "middle", "bottom"] + (0..<8).map({ "y\($0 * 150)" }) {
            let id = "\(base)-\(Int(height))-\(place)"
            try rig.sandbox.dropCard(id: id, title: "Notetaker question for the eng team", extra: before)
            await rig.feed.refresh()
            try await waitUntil("the card") { model.lists?.card(id) != nil }
            model.open(card: id)
            try await settle(rig)
            switch place {
            case "middle": model.detailScroll.scrollTo(y: max(0, (model.detailHeight - 600) / 2))
            case "bottom": model.detailScroll.scrollTo(edge: .bottom)
            case let y where y.hasPrefix("y"): model.detailScroll.scrollTo(y: Double(y.dropFirst()) ?? 0)
            default: break
            }
            try await settle(rig)
            // As the user did: a Tell panel note, so the log shows it and the agent's dots, then its
            // rewrite of the card lands while they show.
            model.actions.setText("Make it a reply in the thread.", for: .card(id))
            await model.actions.sendMessage(.card(id), toCard: id)
            try await settle(rig)
            let (u0, s0) = (TextRunUpdates.count, TextRunUpdates.textSets)
            try rig.sandbox.dropCard(id: id, title: "Notetaker question for the eng team", extra: after)
            await rig.feed.refresh()
            try await waitUntil("the rewrite") { model.lists?.card(id)?.drafts != nil }
            let settled = try await settle(rig)
            let updates = TextRunUpdates.count - u0, sets = TextRunUpdates.textSets - s0
            let idle = TextRunUpdates.count
            try await settle(rig)
            let shown: Bool
            if case .card(let d) = model.detail { shown = d.drafts?.items.count == 1 } else { shown = false }
            report.expect(settled && TextRunUpdates.count == idle && updates <= 60 && sets <= 12 && shown,
                          "a card rewritten while open settles (\(id))",
                          "draft to drafts with a thread reply and a code block in found: \(updates) text run updates, \(sets) text replaced, then idle, the new draft shows")
            try rig.sandbox.removeCard(id: id)
          }
          }
        }

        // The user's second freeze: a plain 20 s refetch of 343 cards on the Now view, with a long
        // card selected and nothing edited. A board that size, the long card open on Now, and
        // 24 refetches: every other one changes the card's text, the rest change nothing.
        for i in 0..<340 {
            _ = try rig.sandbox.dropCard(id: "filler-\(i)", title: "Filler card \(i)", extra: ["found": "Filler text \(i)."])
        }
        let (base, _, long) = Self.cases()[0]
        let id = "\(base)-refetch"
        _ = try rig.sandbox.dropCard(id: id, title: "Notetaker question for the eng team", extra: long)
        model.show(.quest)
        await rig.feed.refresh()
        try await waitUntil("the long card") { model.lists?.card(id) != nil }
        model.open(card: id)
        try await settle(rig)
        var unsettled: [Int] = [], idleUpdates = 0
        for n in 0..<24 {
            if n % 2 == 1 {
                var changed = long
                changed["found"] = (long["found"] as? String ?? "") + "\n\nRefetch \(n) added this line."
                _ = try rig.sandbox.dropCard(id: id, title: "Notetaker question for the eng team", extra: changed)
            }
            let before = TextRunUpdates.count
            await rig.feed.refresh()
            if !(try await settle(rig)) { unsettled.append(n) }
            if n % 2 == 0 { idleUpdates += TextRunUpdates.count - before }
        }
        let open: Bool
        if case .card(let d) = model.detail { open = d.id == id } else { open = false }
        report.expect(unsettled.isEmpty && idleUpdates == 0 && open,
                      "24 refetches of a 342-card board on Now settle with a long card open",
                      "half change the card, half change nothing: \(unsettled.isEmpty ? "all settled" : "unsettled \(unsettled)"), \(idleUpdates) text run updates on the unchanged ones, the card stays open")
    }

    /// The synthetic card, and the user's real one when it is on this Mac (read at run time, never committed).
    static func cases() -> [(String, [String: Any], [String: Any])] {
        let found = (1...3).map { "Paragraph \($0) of what I found, long enough to wrap across a couple of lines in the detail column, with **bold** and a `code span`." }
            .joined(separator: "\n\n")
        let code = "```\n" + (1...8).map { "- Line \($0) of the paste-in text, which runs much wider than the column so the code block scrolls sideways: " + String(repeating: "wide ", count: 20) }
            .joined(separator: "\n") + "\n```"
        let reply = (1...6).map { "Reply line \($0), with *bold* and a link to https://example.com/\($0)." }.joined(separator: "\n")
        let before: [String: Any] = [
            "effort": "quick", "background": "Background for the notetaker question.", "found": found, "recommendation": "Send the reply.",
            "draft": ["kind": "slack", "channel_id": "C0EXAMPLE1", "channel_label": "#eng-notetaker", "body": reply],
            "thread": [["at": "2026-12-08T18:30:00Z", "text": "User: make it a thread reply"]],
        ]
        var after = before
        after["draft"] = NSNull()
        after["found"] = found + "\n\n**If there's no Send button**, paste this into the thread instead:\n\n" + code + "\n\nThen close the card."
        after["drafts"] = [["kind": "slack", "label": "Reply in the thread", "channel_id": "C0EXAMPLE1", "channel_label": "#eng-notetaker",
                            "thread_ts": "1765218000.123456", "body": reply]]
        after["details_for_thread"] = reply
        after["thread"] = [["at": "2026-12-08T18:30:00Z", "text": "User: make it a thread reply"],
                           ["at": "2026-12-08T18:40:00Z", "text": "\(AgentName.current): Done, it now replies under the post."]]
        // The draft read-only after the rewrite, as a sent or sending card shows it: its body
        // becomes selectable text.
        var sent = after
        sent["drafts"] = [["kind": "slack", "label": "Reply in the thread", "channel_id": "C0EXAMPLE1", "channel_label": "#eng-notetaker",
                           "thread_ts": "1765218000.123456", "body": reply + "\n" + found, "status": "sent", "url": "https://example.com/p1"]]
        var sending = after
        sending["status"] = "sending"
        var out = [("rewrite-sample", before, after), ("rewrite-sent", before, sent), ("rewrite-sending", before, sending)]
        let real = FileManager.default.homeDirectoryForCurrentUser.appending(path: "fleet/out/cards/notetaker-eng-ask.json")
        if let data = try? Data(contentsOf: real), var card = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let drafts = card["drafts"] as? [[String: Any]], var first = drafts.first, let realFound = card["found"] as? String {
            card.removeValue(forKey: "owner")
            var old = card
            old["drafts"] = NSNull()
            first.removeValue(forKey: "thread_ts")
            first.removeValue(forKey: "label")
            old["draft"] = first
            old["found"] = realFound.components(separatedBy: "```").first ?? realFound
            out.append(("rewrite-real", old, card))
        }
        return out
    }

    /// Draws until three passes in a row update no text run. False when it never settles in 3 seconds.
    @discardableResult
    private func settle(_ rig: NativeRig) async throws -> Bool {
        var quiet = 0
        for _ in 0..<60 where quiet < 3 {
            let before = TextRunUpdates.count
            rig.render()
            try await Task.sleep(for: .milliseconds(50))
            quiet = TextRunUpdates.count == before ? quiet + 1 : 0
        }
        return quiet >= 3
    }
}

/// Fails a check run at once when the main thread stops answering, by printing the failure and
/// exiting from a background thread.
final class HangTrip: @unchecked Sendable {
    private let lock = NSLock()
    private var beat = Date()
    private var cancelled = false

    init(after seconds: TimeInterval, what: String) {
        Thread.detachNewThread { [self] in
            while true {
                Thread.sleep(forTimeInterval: 0.25)
                DispatchQueue.main.async { self.lock.withLock { self.beat = Date() } }
                let (last, done) = lock.withLock { (beat, cancelled) }
                if done { return }
                if Date().timeIntervalSince(last) > seconds {
                    print("FAIL  the main thread stopped answering for \(Int(seconds)) s after \(what)")
                    fflush(stdout)
                    exit(3)
                }
            }
        }
    }

    func cancel() { lock.withLock { cancelled = true } }
}
