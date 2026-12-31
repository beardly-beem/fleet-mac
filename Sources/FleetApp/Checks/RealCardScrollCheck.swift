import AppKit
import FleetModel
import FleetUI
import Foundation

/// Scrolling up a long real card holds: a card from the running board (read at run time, never
/// saved) is copied into the sandbox, and in both its body and its Tell panel log the user's finger
/// scrolls up partway, then lets go. The log must stay where they left it for 3 seconds while the
/// board refreshes, once with the card file rewritten and once with a new note from the agent.
@MainActor
struct RealCardScrollCheck {
    static let liveBoard = URL(string: "http://127.0.0.1:4317/api/cards")!
    static let cardID = ProcessInfo.processInfo.environment["CHLOE_SCROLL_CARD"] ?? "big-alert-card"

    func run(into report: inout CheckReport) async throws {
        let (data, _) = try await URLSession.shared.data(from: Self.liveBoard)
        let cards = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["cards"] as? [[String: Any]] ?? []
        guard let real = cards.first(where: { $0["id"] as? String == Self.cardID }) else {
            throw CheckError.missing("card \(Self.cardID) on the running board")
        }
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model, window = rig.native.window
        window.setContentSize(NSSize(width: 1512, height: 900))  // the user's window
        var card = real.filter { ["background", "found", "recommendation", "drafts", "draft", "choices", "thread", "project", "created", "source", "effort"].contains($0.key) }
        let title = real["title"] as? String ?? Self.cardID
        func write() throws { _ = try rig.sandbox.dropCard(id: Self.cardID, title: title, extra: card) }
        try write()
        await rig.feed.refresh()
        try await waitUntil("the card on the board") { model.lists?.card(Self.cardID) != nil }
        model.show(.everything)
        model.select(.card(Self.cardID))
        model.showInspector = true
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
        let notes = (card["thread"] as? [Any])?.count ?? 0

        var refresh = 0
        func refreshes(at tick: Int) async throws {
            switch tick {
            case 10:  // the card file rewritten as it was: a fetch that changes nothing the user sees
                try write()
            case 30:  // a new note from the agent on the card
                var thread = card["thread"] as? [[String: Any]] ?? []
                refresh += 1
                thread.append(["at": Date().formatted(.iso8601), "text": "A new note while the user reads, \(refresh)."])
                card["thread"] = thread
                try write()
            case 40:  // a fetch that catches the card file half written, as a plain write can
                let path = rig.sandbox.cardsFolder.appending(path: "\(Self.cardID).json")
                try Data("{\"title\": ".utf8).write(to: path)
                await rig.feed.refresh()
                for _ in 0..<3 { rig.render(); try await Task.sleep(for: .milliseconds(30)) }
                try write()
            case 50: break  // a plain fetch
            default: return
            }
            await rig.feed.refresh()
        }

        // A trackpad scroll runs as a live scroll (SwiftUI sees the user's scroll phase). A mouse
        // wheel moves the clip view with no live scroll and no phase.
        let targets: [(String, () -> NSScrollView?)] = [("the card body", { Self.detail(in: window) }), ("Tell \(AgentName.midSentence)", { ChatScrollCheck.tellChloeLog(in: window) })]
        for wheel in [false, true] {
            for (name, find) in targets {
                let what = "\(name) with a \(wheel ? "mouse wheel" : "trackpad")"
                guard let scroll = find(), let doc = scroll.documentView else { report.fail("scrolling up \(what) holds", "no scroll view"); continue }
                scroll.contentView.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? max(0, doc.frame.height - scroll.contentView.bounds.height) : 0))
                scroll.reflectScrolledClipView(scroll.contentView)
                for _ in 0..<15 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
                var moves: [String] = []
                var last = ChatScrollCheck.fromTop(find() ?? scroll)
                let start = last
                let steps = 150
                // The content's height with the same notes: it must not swing as rows come into
                // view, since a log anchored to its end moves by every change below the screen.
                // Two stretches with the same notes: before the note added at step 100, and once it
                // has measured in, from step 120.
                var heights: [[CGFloat]] = [[], []]
                for step in 0..<steps {
                    let log = find() ?? scroll
                    if wheel {
                        let clip = log.contentView, flipped = log.documentView?.isFlipped ?? true
                        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y + (flipped ? -6 : 6)))
                        log.reflectScrolledClipView(clip)
                    } else {
                        ChatScrollCheck.liveScroll(log, by: 6, step: step, of: steps)
                    }
                    if step == 40 || step == 100 { try await refreshes(at: step == 40 ? 10 : 30) }
                    rig.render()
                    try await Task.sleep(for: .milliseconds(8))
                    rig.render()
                    let h = (find() ?? scroll).documentView?.frame.height ?? 0
                    if step < 100 { heights[0].append(h) } else if step >= 120 { heights[1].append(h) }
                    let top = ChatScrollCheck.fromTop(find() ?? scroll)
                    if top > last + 1 { moves.append("step \(step): pulled down \(Int(top - last))") }
                    last = top
                }
                let held = last
                let swing = heights.map { ($0.max() ?? 0) - ($0.min() ?? 0) }.max() ?? 0
                // Let go: 3 seconds, a look every 50 ms, with three fetches.
                for tick in 0..<60 {
                    try await refreshes(at: tick)
                    rig.render()
                    try await Task.sleep(for: .milliseconds(50))
                    let top = ChatScrollCheck.fromTop(find() ?? scroll)
                    if abs(top - held) > 1 { moves.append("\(tick * 50) ms after letting go: moved \(Int(top - held))") }
                }
                report.expect(swing <= 2, "\(what): the content's height holds while the user scrolls",
                              "with the same notes it ranged over \(Int(swing)) pt, before and after a new note")
                report.expect(moves.isEmpty && start - held > 300, "scrolling up \(what) on a long real card holds for 3 s",
                              moves.isEmpty ? "\(Self.cardID) (\(notes) notes): up \(Int(start - held)) points through two fetches, then still for 3 s through four more, one with the card file half written"
                                            : moves.prefix(6).joined(separator: "; "))
            }
        }
    }

    /// The card's detail: of the outermost scroll views on screen that are not text boxes, the one
    /// just left of the Tell panel's log.
    static func detail(in window: NSWindow) -> NSScrollView? {
        func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
        let logs = window.contentView.map(all)?
            .filter { !($0.documentView is NSTextView) && !$0.isHiddenOrHasHiddenAncestor && $0.window != nil } ?? []
        let outer = logs.filter { log in !logs.contains { $0 !== log && log.isDescendant(of: $0) } }
            .sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        return outer.count >= 2 ? outer[outer.count - 2] : nil
    }
}
