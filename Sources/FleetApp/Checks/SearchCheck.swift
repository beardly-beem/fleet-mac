import AppKit
import FleetModel
import FleetUI
import Foundation

/// The search palette: the same queries give the same results as the web page's own `spSearch`
/// on the sandbox board, and a keyboard-only run opens, moves, opens a result and closes.
@MainActor
struct SearchCheck {
    static let queries = ["", "rollout", "reply", "the", "dana thread", "key", "signed", "pr", "EXPORT", "nothing-matches-this"]

    static let pageScript = """
        const plain = (h) => { const d = document.createElement('div'); d.innerHTML = h || ''; return d.textContent; };
        return JSON.stringify(spSearch(spTerms(q)).map(([g, l]) => [g, l.map((o) => [o.title, plain(o.snip), o.snip ? '' : o.meta])]));
        """

    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: true)
        defer { rig.stop() }
        _ = try await rig.page("await refresh(true); return ''")
        let model = rig.model
        guard let board = model.lists?.board else { throw CheckError.timedOut("board") }

        var issues: [String] = []
        var counted = 0
        for q in Self.queries {
            let web = try JSONSerialization.jsonObject(with: Data(try await rig.page(Self.pageScript, ["q": q]).utf8)) as? [[Any]] ?? []
            let webLines = web.flatMap { g -> [String] in
                let name = g.first as? String ?? ""
                return (g.last as? [[String]] ?? []).map { ([name] + $0).joined(separator: " | ") }
            }
            let nativeLines = Search.run(Search.terms(q), board: board).flatMap { g in
                g.results.map { [g.group.rawValue, $0.title, $0.snippet ?? "", $0.snippet == nil ? $0.meta : ""].joined(separator: " | ") }
            }
            counted += nativeLines.count
            if webLines != nativeLines { issues.append("\"\(q)\": \(NativeParityCheck.diff(nativeLines, webLines))") }
        }
        report.expect(issues.isEmpty, "the same query gives the same results as the web board",
                      issues.isEmpty ? "\(Self.queries.count) queries, \(counted) results: group, order, title, snippet, project and source" : issues.joined(separator: "; "))

        // Keyboard only: Cmd+K opens with the field focused, typing filters, Down moves, Return
        // opens the result in its view, Esc and Ctrl+K close.
        let window = rig.native.window
        let menu = MainMenu.make(openBoard: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), commands: rig.native)
        func press(_ key: Key, _ mods: KeyModifiers = []) {
            guard let event = NativeKeysCheck.event(key, mods, window: window) else { return }
            if menu.performKeyEquivalent(with: event) { return }
            window.sendEvent(event)
        }
        press(.character("k"), .command)
        try await waitUntil("the search field has the cursor") {
            rig.render()
            return model.search != nil && window.firstResponder is NSTextView
        }
        for c in "reply" { window.firstResponder?.insertText(String(c)) }
        try await waitUntil("results for reply") { model.search?.query == "reply" }
        let flat = model.search?.flat ?? []
        press(.down)
        let moved = model.search?.index == 1
        press(.return)
        let wanted = flat.count > 1 ? flat[1] : nil
        report.expect(moved && model.search == nil && model.selection == wanted?.target && wanted.map { model.view == Search.view(for: $0, lists: model.lists!) } == true,
                      "Cmd+K, type, Down and Return open the second result in its view",
                      "\(flat.count) results for reply, opened \(wanted?.title ?? "-") in \(model.view.title)")

        press(.character("k"), .control)
        let ctrlOpens = model.search != nil
        rig.render()
        try await waitUntil("the field again") { rig.render(); return window.firstResponder is NSTextView }
        press(.escape)
        let escCloses = model.search == nil
        press(.character("k"), .command)
        press(.character("k"), .command)
        report.expect(ctrlOpens && escCloses && model.search == nil, "Ctrl+K opens, Esc and Cmd+K again close", "")

        // The cursor is in the search field as soon as the palette shows, from wherever the
        // keyboard was: the list, the detail, or the Tell panel's box (a text view itself, so the
        // field's own editor must have it). Two frames at most, never a wait.
        func searchHasCursor() -> Bool {
            guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return false }
            return (editor.delegate as? NSTextField)?.placeholderString == "Search cards and waiting items"
        }
        // Through the whole app, as the user's key travels: NSApp, the key window, the main menu.
        let oldMenu = NSApp.mainMenu
        NSApp.mainMenu = menu
        defer { NSApp.mainMenu = oldMenu }
        window.makeKey()
        var places: [String] = []
        for place in ["list", "detail", "Tell \(AgentName.midSentence)'s box", "just after Cmd+R"] {
            model.open(card: "fx-slack-thread")
            rig.render()
            switch place {
            case "detail": press(.return)
            case "Tell \(AgentName.midSentence)'s box":
                _ = model.perform(.replyToChloe)
                try? await waitUntil("Tell \(AgentName.midSentence)'s box", timeout: .seconds(3)) { rig.render(); return window.firstResponder is MessageTextView }
            case "just after Cmd+R":
                // The box's ask for the keyboard is still pending when Cmd+K lands.
                model.hideTellChloe()
                rig.render()
                _ = model.perform(.replyToChloe)
            default: break
            }
            if place != "just after Cmd+R" { rig.render() }
            if let e = NativeKeysCheck.event(.character("k"), .command, window: window) { NSApp.sendEvent(e) }
            var frames = 0
            while !searchHasCursor() && frames < 20 {
                rig.render()
                try await Task.sleep(for: .milliseconds(16))
                frames += 1
            }
            // A late ask from the box must not take the field's cursor afterwards.
            if place == "just after Cmd+R" {
                for _ in 0..<10 { rig.render(); try await Task.sleep(for: .milliseconds(30)) }
                if !searchHasCursor() { frames = 99 }
            }
            places.append("\(place): \(searchHasCursor() ? "\(frames) frames" : "no cursor") (\(type(of: window.firstResponder as Any)))")
            press(.escape)
            if model.search != nil { model.closeSearch() }
            rig.render()
        }
        report.expect(places.allSatisfy { $0.contains("frames") && (Int($0.split(separator: ":")[1].split(separator: " ")[0]) ?? 99) <= 2 },
                      "Cmd+K puts the cursor in the search field at once", places.joined(separator: "; "))

        // Speed: the sandbox's cards copied to 500, through the model as a keystroke goes.
        let cards: Data = try await rig.client.get("/api/cards")
        var json = try JSONSerialization.jsonObject(with: cards) as? [String: Any] ?? [:]
        let base = json["cards"] as? [[String: Any]] ?? []
        json["cards"] = (0..<500).map { i -> [String: Any] in
            var c = base[i % base.count]
            c["id"] = "\(c["id"] ?? "card")-\(i)"
            return c
        }
        let big = try JSONDecoder().decode(BoardSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        let speed = BoardModel(view: .everything, chatSeen: nil)
        speed.apply(board: big, chat: [])
        speed.openSearch()
        var slowest = Duration.zero
        for q in ["r", "re", "rep", "repl", "reply", "reply d", "reply da", "reply dana"] {
            let start = ContinuousClock.now
            speed.setSearchQuery(q)
            slowest = max(slowest, ContinuousClock.now - start)
        }
        report.expect(slowest < .milliseconds(50), "a keystroke updates the results within 50 ms with 500 cards",
                      "slowest keystroke \(slowest.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))) on \(big.cards.count) cards")
    }
}
