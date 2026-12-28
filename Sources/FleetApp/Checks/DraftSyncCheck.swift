import AppKit
import FleetModel
import FleetUI
import Foundation

/// A card's draft rewritten on the board while the app shows it. On 2026-12-08 the agent cut a
/// Slack draft from a long body to a short one and the app's Draft box kept the long one, even
/// after the user reopened the card, so Send could have posted the old text. The box must follow the
/// board unless the user has unsaved typing. Then the app says the draft changed and refuses to save
/// or send until he picks Use new or Keep mine. Each step reads the real text box on screen.
@MainActor
struct DraftSyncCheck {
    static let long = """
        *Channel partners: test plan agreed*
        • 3 phases: validate first with no CRM writes, then write-back for about 5 accounts, then a rollout with a backfill.
        • Pass bar: at least 20 interactions, at most 1 wrong-account match, and the three owners sign off.
        • Phase 1 starts once the shared review sheet is built. Owners, dates and open items are in the thread below.
        • Open: who reviews the wrong-account matches, and whether the backfill runs before or after sign-off.
        """
    static let short = "*Channel partners: test plan agreed*\n• 3 phases, pass bar agreed. Details in the thread."
    static let mine = " the user added this line."

    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model, actions = model.actions
        let window = rig.native.window

        func slack(_ body: String) -> [String: Any] {
            ["kind": "slack", "channel_id": "C0000000001", "channel_label": "#rollout", "body": body]
        }
        func drop(_ id: String, _ extra: [String: Any]) async throws {
            try rig.sandbox.dropCard(id: id, title: "Post the agreed test plan", extra: extra)
            await rig.feed.refresh()
            try await waitUntil("\(id) in the app") {
                guard let c = rig.model.lists?.card(id) else { return false }
                return Self.sameDrafts(c, extra)
            }
            try await settle(rig)
        }
        func card(_ id: String) throws -> Card {
            guard let c = model.lists?.card(id) else { throw CheckError.timedOut("card \(id)") }
            return c
        }
        /// The draft boxes on screen, top to bottom.
        func boxes() -> [NSTextView] {
            rig.render()
            return Self.views(in: window.contentView?.superview).filter {
                $0.isEditable && !$0.isFieldEditor && !($0 is MessageTextView) && $0.window != nil && !$0.isHiddenOrHasHiddenAncestor
            }
            .sorted { $0.convert(NSPoint.zero, to: nil).y > $1.convert(NSPoint.zero, to: nil).y }
        }
        /// The notice is up when the first box sits at least 40 points below where it sits with none.
        var plain: CGFloat = 0
        func noticeShows(_: NSWindow) -> Bool {
            guard let y = Self.top(of: boxes().first) else { return false }
            return y - plain >= 40
        }
        func firstBox() throws -> NSTextView {
            guard let box = boxes().first else { throw CheckError.timedOut("an editable draft box") }
            return box
        }
        func type(_ text: String, into box: NSTextView) async throws {
            window.makeFirstResponder(box)
            box.setSelectedRange(NSRange(location: (box.string as NSString).length, length: 0))
            box.insertText(text, replacementRange: box.selectedRange())
            try await settle(rig)
        }

        // 1. Nothing typed: the box follows the board, also after reopening the card.
        let id = "ds-rewrite"
        try await drop(id, ["draft": slack(Self.long)])
        model.open(card: id)
        try await settle(rig)
        let before = boxes().first?.string
        plain = Self.top(of: boxes().first) ?? .infinity
        try await drop(id, ["draft": slack(Self.short)])
        let after = boxes().first?.string
        model.open(card: "fx-slack-thread")
        try await settle(rig)
        model.open(card: id)
        try await settle(rig)
        let reopened = boxes().first?.string
        report.expect(before == Self.long && after == Self.short && reopened == Self.short && actions.edits[id] == nil,
                      "the draft box follows a rewrite on the board",
                      "long body to short while open: the box showed \(after?.count ?? 0) characters (short is \(Self.short.count)), \(reopened?.count ?? 0) after reopening, no edit held")

        // 2. The box has the keyboard but nothing typed: still follows, and leaving it saves nothing.
        window.makeFirstResponder(boxes().first)
        try await drop(id, ["draft": slack(Self.long)])
        let focusedShows = boxes().first?.string
        window.makeFirstResponder(nil)
        try await settle(rig)
        let held = actions.value(.body, on: try card(id))
        report.expect(focusedShows == Self.long && actions.edits[id] == nil && held == Self.long,
                      "a box with the keyboard follows a rewrite too",
                      "rewritten while the box had the keyboard: it showed the new body, and leaving it held no edit")

        // 3. The user typed: his text stays, the app says the draft changed, and nothing saves or sends.
        try await type(Self.mine, into: firstBox())
        let typed = Self.long + Self.mine
        let sendsBefore = fakeSends(rig), promptsBefore = await rig.signer.count
        try await drop(id, ["draft": slack(Self.short)])
        var c = try card(id)
        let kept = boxes().first?.string
        await actions.send(c, .draft)
        await actions.save(c)
        try await settle(rig)
        let promptsAfter = await rig.signer.count
        let refused = actions.message(.drafts(id)) == DraftEdits.pickFirst && fakeSends(rig) == sendsBefore
            && promptsAfter == promptsBefore && savedEdits(rig, id).isEmpty
        report.expect(kept == typed && actions.changedOnBoard(nil, on: c) && refused && noticeShows(window),
                      "unsaved typing is kept and Send waits for a pick",
                      "the board rewrote the draft under the user's typing: his text stayed, the notice showed, Send and Save edits did nothing (no Touch ID, no send, no save)")

        actions.useNew(c, index: nil)
        try await settle(rig)
        report.expect(boxes().first?.string == Self.short && actions.edits[id] == nil && !noticeShows(window),
                      "Use new shows the board's draft", "after Use new the box held the board's short body and no edit")

        // 4. Keep mine sends the user's text.
        try await type(Self.mine, into: firstBox())
        try await drop(id, ["draft": slack(Self.long)])
        c = try card(id)
        actions.keepMine(c, index: nil)
        try await settle(rig)
        let boxText = boxes().first?.string, notice = noticeShows(window)
        let mineShows = boxText == Self.short + Self.mine && !actions.changedOnBoard(nil, on: c) && !notice
        await actions.send(c, .draft)
        c = try await served(rig, id) { $0.status == .known(.sent) }
        let posted = lastSlackText(rig)
        report.expect(mineShows && posted == Self.short + Self.mine && c.draft?.body == Self.short + Self.mine,
                      "Keep mine sends the user's text",
                      "after Keep mine the box kept his text and Send posted exactly it (box \(boxText == Self.short + Self.mine ? "his text" : "\(boxText?.count ?? 0) characters"), notice \(notice ? "up" : "gone"), posted \(posted == Self.short + Self.mine ? "his text" : posted.map { "\($0.count) characters" } ?? "nothing"))")

        // 5. A single draft becomes several while the user typed: his text is set aside, never saved.
        let shape = "ds-shape"
        try await drop(shape, ["draft": slack(Self.long)])
        model.open(card: shape)
        try await settle(rig)
        plain = Self.top(of: boxes().first) ?? .infinity
        try await type(Self.mine, into: firstBox())
        try await drop(shape, ["draft": NSNull(), "drafts": [slack(Self.short)]])
        c = try card(shape)
        let aside = actions.setAside(shape)
        let shownItem = boxes().first?.string
        report.expect(aside == Self.long + Self.mine && shownItem == Self.short && !actions.changedOnBoard(0, on: c)
                      && actions.edits[shape]?.saves(on: c).isEmpty == true && noticeShows(window),
                      "draft becoming drafts sets the user's edits aside",
                      "the box shows the new item's body, the notice offers his \(aside?.count ?? 0) characters to copy, and nothing of his is saved")
        actions.discardSetAside(shape)
        try await settle(rig)
        report.expect(actions.edits[shape] == nil && !noticeShows(window), "Discard clears the set-aside edits", "the notice went and no edit is held")

        // 6. A new item is added (a thread reply after a send): the user's edit to item 1 stands.
        let thread = "ds-thread"
        try await drop(thread, ["drafts": [slack(Self.long)]])
        model.open(card: thread)
        try await settle(rig)
        plain = Self.top(of: boxes().first) ?? .infinity
        try await type(Self.mine, into: firstBox())
        try await drop(thread, ["drafts": [slack(Self.long), slack(Self.short)]])
        c = try card(thread)
        let shown = boxes().map(\.string)
        report.expect(shown == [Self.long + Self.mine, Self.short] && actions.isDirty(.item(0), on: thread) && !actions.changedOnBoard(0, on: c)
                      && actions.setAside(thread) == nil && !noticeShows(window),
                      "a new item leaves the user's edit alone", "item 1 kept his typing with no notice, and item 2 shows the new reply")

        // 7. An item rewritten under his edit, on a card with several.
        try await drop(thread, ["drafts": [slack(Self.short), slack(Self.short)]])
        c = try card(thread)
        await actions.send(c, .all)
        report.expect(actions.changedOnBoard(0, on: c) && actions.message(.drafts(thread)) == DraftEdits.pickFirst && noticeShows(window)
                      && boxes().first?.string == Self.long + Self.mine,
                      "an item rewritten under an edit waits for a pick", "Send all did nothing and item 1 shows the notice with his text kept")
    }

    /// Whether the app has taken the card's new drafts.
    private static func sameDrafts(_ c: Card, _ extra: [String: Any]) -> Bool {
        let body = (extra["draft"] as? [String: Any])?["body"] as? String
        let bodies = (extra["drafts"] as? [[String: Any]])?.compactMap { $0["body"] as? String }
        return c.draft?.body == body && c.drafts?.map(\.body) == bodies
    }

    /// Where the first draft box's top sits in the card's scrolling content. The notice sits
    /// above the box and pushes it down. SwiftUI builds no accessibility tree off screen, so
    /// this is how the check sees it.
    private static func top(of box: NSTextView?) -> CGFloat? {
        guard let box, let own = box.enclosingScrollView,
              let content = own.superview?.enclosingScrollView?.documentView else { return nil }
        let r = box.convert(box.bounds, to: content)
        return content.isFlipped ? r.minY : content.bounds.height - r.maxY
    }

    private func fakeSends(_ rig: NativeRig) -> Int {
        connectorLog(rig).count
    }

    private func connectorLog(_ rig: NativeRig) -> [[String: Any]] {
        ((try? String(contentsOf: rig.sandbox.root.appending(path: "state/fake-connector.jsonl"), encoding: .utf8)) ?? "")
            .split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    /// The text of the last Slack message the sandbox's connector was asked to post.
    private func lastSlackText(_ rig: NativeRig) -> String? {
        let args = connectorLog(rig).last?["args"] as? [String: Any]
        return (args?["text"] ?? args?["message"] ?? args?["body"]) as? String
    }

    private func savedEdits(_ rig: NativeRig, _ id: String) -> [String: Any] {
        let all = try? JSONSerialization.jsonObject(with: Data(contentsOf: rig.sandbox.root.appending(path: "state/board.json"))) as? [String: Any]
        return ((all?["cards"] as? [String: Any])?[id] as? [String: Any])?["edits"] as? [String: Any] ?? [:]
    }

    private func served(_ rig: NativeRig, _ id: String, _ condition: @escaping (Card) -> Bool) async throws -> Card {
        var last: Card?
        try await waitUntil("\(id) on the server") {
            await rig.feed.refresh()
            last = rig.model.lists?.card(id)
            return last.map(condition) ?? false
        }
        return last!
    }

    private static func views(in view: NSView?) -> [NSTextView] {
        guard let view else { return [] }
        return ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap { views(in: $0) }
    }

    private func settle(_ rig: NativeRig) async throws {
        for _ in 0..<6 {
            rig.render()
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
