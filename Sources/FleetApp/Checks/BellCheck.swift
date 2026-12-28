import AppKit
import FleetAPI
import FleetModel
import Sandbox

/// The title bar bell against a sandbox server: it lists what the menu bar menu lists (one
/// model), new cards and the agent's replies first and the cards that wait on a choice, a failed
/// send or a failing watcher source after them. Its count is in the title bar, and a pick opens
/// the card or the chat and marks it read, as its check does: it leaves the list until its card
/// changes. A long count shows whole, and Clear all empties the list, also after a relaunch.
@MainActor
struct BellCheck {
    func run(into report: inout CheckReport) async throws {
        let sandbox = try await Task.detached { try Sandbox.start() }.value
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: .sandbox(sandbox))
        let file = StateFile<Attention.Saved>(url: sandbox.root.appending(path: "app-attention.json"))
        let store = BoardStore(diff: Attention.savedDiff(file))
        let attention = Attention(store: store, notifier: Notifier(deliver: { _ in }), file: file)
        let native = NativeBoard(placement: .offScreen, defaults: .scratch())
        native.window.setContentSize(NSSize(width: 1280, height: 820))
        native.show()
        defer { native.window.orderOut(nil) }
        Wiring.connectNative(native, board: { sandbox.url }, store: store, attention: attention)
        let feed = BoardFeed(client: client, fleetRoot: sandbox.root)
        store.start(feed: feed)
        defer { store.stop(); withExtendedLifetime(attention) {} }
        try await waitUntil("first fetch") { native.model.lists != nil && !native.model.needsYou.isEmpty }
        let model = native.model
        func render() {
            (native.window.contentView?.superview ?? native.window.contentView)?.layoutSubtreeIfNeeded()
            native.window.displayIfNeeded()
        }

        let standing = model.needsYou.map(\.kind)
        report.expect(model.needsYou == attention.needsYou() && standing.contains("Waiting on your choice"),
                      "the bell lists the cards that wait on the user", "\(model.needsYou.count) items: \(Set(standing).sorted())")

        try sandbox.dropCard(id: "bell-new", title: "A card for the bell")
        try sandbox.appendChat(["id": "bell-chat", "at": Date().formatted(.iso8601), "from": "chloe", "text": "A reply for the bell", "files": []])
        try await waitUntil("both new items") { model.needsYou.prefix(2).map(\.title).sorted() == ["A card for the bell", "A reply for the bell"] }
        report.expect(model.needsYou == attention.needsYou(), "the bell and the menu bar menu list the same items, newest first",
                      model.needsYou.prefix(4).map { "\($0.title) / \($0.kind)" }.joined(separator: "; "))

        // The badge in the title bar's status pill: its picture changes with the count, and is
        // plain with nothing to show. (Off screen, SwiftUI exposes no accessibility tree to read.)
        func pill() async throws -> Data? {
            render()
            try await Task.sleep(for: .milliseconds(150))
            render()
            let window = native.window
            let image = try Snapshot.image(window)
            guard let r = NativeKeysCheck.statusPillFrame(in: window, clear: 0) else { return nil }
            let scale = CGFloat(image.width) / window.frame.width
            let crop = CGRect(x: r.minX * scale, y: (window.frame.height - r.maxY) * scale, width: r.width * scale, height: r.height * scale)
            return image.cropping(to: crop)?.dataProvider?.data as Data?
        }
        /// How wide the bell's badge is, in points: the first wide run of red columns in the
        /// status pill (the chat button's badge is the second).
        func badgeWidth() async throws -> CGFloat {
            render()
            try await Task.sleep(for: .milliseconds(150))
            render()
            let window = native.window
            guard let r = NativeKeysCheck.statusPillFrame(in: window, clear: 0) else { return 0 }
            let image = try Snapshot.image(window)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let scale = CGFloat(image.width) / window.frame.width
            let top = CGFloat(image.height) / scale - r.maxY
            func red(_ x: Int) -> Bool {
                (Int(top * scale)..<Int((top + r.height) * scale)).contains { y in
                    // The snapshot's own color space (the display's): converting it moved the
                    // badge's red out of range. Red, not the ring's orange: green and blue match.
                    guard let c = bitmap.colorAt(x: x, y: y) else { return false }
                    return c.redComponent > 0.75 && c.greenComponent < 0.45 && abs(c.greenComponent - c.blueComponent) < 0.1
                }
            }
            // Runs of red columns, left to right. Edge pixels of the orange usage ring make runs
            // of a point or two, so the badge is the first run at least 8 points wide.
            var runs: [Int] = [], length = 0
            for x in Int(r.minX * scale)..<Int(r.maxX * scale) {
                if red(x) { length += 1 } else if length > 0 { runs.append(length); length = 0 }
            }
            return CGFloat(runs.first { CGFloat($0) >= 8 * scale } ?? 0) / scale
        }

        let listed = model.needsYou
        let withCount = try await pill()
        model.needsYou = []
        let without = try await pill()
        model.needsYou = Array(listed.prefix(1))
        let withOne = try await pill()
        let one = try await badgeWidth()
        model.needsYou = Array(repeating: listed[0], count: 12)
        let twelve = try await badgeWidth()
        model.needsYou = Array(repeating: listed[0], count: 120)
        let many = try await badgeWidth()
        model.needsYou = listed
        report.expect(one > 10 && twelve > one + 3 && many > twelve + 3, "a long count shows whole on the bell",
                      "the badge is \(Int(one)) pt wide for 1, \(Int(twelve)) pt for 12 and \(Int(many)) pt for 99+ (cut to \"...\" it stays narrow)")
        report.expect(withCount != nil && withCount != without && withOne != without && withOne != withCount,
                      "the bell shows its count in the title bar", "the status pill draws differently for \(listed.count) items, 1 item and none")

        model.showingBell = true
        render()
        let count = model.needsYou.count
        guard let newCard = model.needsYou.first(where: { $0.title == "A card for the bell" }) else { throw CheckError.missing("the new card in the bell") }
        model.open(newCard)
        try await waitUntil("the card leaves the list") { model.needsYou.count == count - 1 }
        report.expect(model.selection == .card("bell-new") && !model.showingBell, "a card in the bell opens it and leaves the list",
                      "the board shows \(model.selection.map { "\($0)" } ?? "nothing"), \(model.needsYou.count) left")
        guard let reply = model.needsYou.first(where: { $0.target == .chat }) else { throw CheckError.missing("the chat reply in the bell") }
        model.open(reply)
        try await waitUntil("the reply leaves the list") { !model.needsYou.contains { $0.target == .chat } }
        report.expect(model.selection == .chat, "a chat reply in the bell opens the chat", "the board shows \(model.selection.map { "\($0)" } ?? "nothing")")

        // Opening a card that waits on a choice from the bell marks it read, as its check does:
        // it goes, and comes back when the card changes.
        guard let waiting = model.needsYou.first(where: { $0.kind == "Waiting on your choice" }), case .card(let id)? = waiting.target else {
            throw CheckError.missing("a card waiting on a choice")
        }
        model.open(waiting)
        let gone = model.selection == .card(id) && !model.needsYou.contains { $0.key == waiting.key } && model.needsYou == attention.needsYou()
        try await Task.sleep(for: .seconds(1.1))  // the card's stamp is its file's time, in seconds
        let card = try JSONSerialization.jsonObject(with: Data(contentsOf: sandbox.root.appending(path: "out/cards/\(id).json"))) as! [String: Any]
        try JSONSerialization.data(withJSONObject: card.merging(["choices": ((card["choices"] as? [String]) ?? []) + ["A new choice"]]) { $1 })
            .write(to: sandbox.root.appending(path: "out/cards/\(id).json"))
        try await waitUntil("the changed card comes back") { model.needsYou.contains { $0.key == waiting.key } }
        report.expect(gone, "opening a card from the bell marks it read until its card changes",
                      "\(waiting.title) opened, left the list and came back when \(AgentName.midSentence) added a choice")

        // The check beside it marks it read too.
        guard let back = model.needsYou.first(where: { $0.key == waiting.key }) else { throw CheckError.missing("the changed card") }
        model.onMarkRead(back)
        report.expect(!model.needsYou.contains { $0.key == waiting.key }, "mark as read takes an item off the bell", "\(model.needsYou.count) left")

        // Clear all, then a relaunch on the same saved state.
        model.onMarkRead(nil)
        let cleared = model.needsYou.isEmpty && attention.needsYou().isEmpty
        let again = Attention(store: BoardStore(diff: Attention.savedDiff(file)), notifier: Notifier(deliver: { _ in }), file: file)
        let afterRelaunch = again.unseen.needsYou(board: store.board, chat: store.chat, now: .now)
        report.expect(cleared && afterRelaunch.isEmpty, "Clear all empties the bell, also after a relaunch",
                      "\(model.needsYou.count) left, \(afterRelaunch.count) after a relaunch")
    }
}
