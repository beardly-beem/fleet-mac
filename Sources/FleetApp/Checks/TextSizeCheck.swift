import AppKit
import FleetModel
import FleetUI
import Foundation

/// The text size: Cmd+=, Cmd+- and Cmd+0 change every text the board draws, and at the
/// largest step a long card, the chat, the Tell panel and the list still lay out whole. The long
/// card is ev_f99a40's real text, read from the user's fleet folder into the sandbox at run time
/// (never committed), or a long sample when that card is gone.
@MainActor
struct TextSizeCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop(); TextScale.shared.step = 0 }
        let model = rig.model, window = rig.native.window
        TextScale.shared.step = 0

        let real = FileManager.default.homeDirectoryForCurrentUser.appending(path: "fleet/out/cards/ev_f99a40.json")
        var long: [String: Any] = ["background": RerenderSettlesCheck.long, "found": RerenderSettlesCheck.long,
                                   "recommendation": RerenderSettlesCheck.long, "effort": "focus"]
        var source = "a long sample"
        if let data = try? Data(contentsOf: real), let card = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            long = card.filter { ["background", "found", "recommendation", "effort", "choices"].contains($0.key) }
            source = "ev_f99a40's text"
        }
        let id = "size-long"
        try rig.sandbox.dropCard(id: id, title: "A long card at every text size", extra: long)
        try rig.sandbox.dropCard(id: "size-thread", title: "A card with a Tell \(AgentName.midSentence) thread", extra: [
            "reply": RerenderSettlesCheck.long, "effort": "quick",
        ])
        for n in 0..<6 {
            try rig.sandbox.appendChat(["id": "size-\(n)", "at": "2026-12-08T1\(n):00:00Z", "from": n % 2 == 0 ? "chloe" : "user",
                                        "text": n % 2 == 0 ? RerenderSettlesCheck.long : "A short note from the user, number \(n)."])
        }
        await rig.feed.refresh()
        try await waitUntil("the cards") { model.lists?.card(id) != nil && model.lists?.card("size-thread") != nil }

        // The keys: each step up and down, the ends hold, Cmd+0 goes back.
        var steps: [Int] = []
        for _ in 0..<12 { _ = model.perform(.textBigger); steps.append(TextScale.shared.step) }
        let topHeld = steps.last == TextSize.steps.upperBound && steps.filter { $0 == TextSize.steps.upperBound }.count > 1
        _ = model.perform(.textSmaller)
        let down = TextScale.shared.step
        _ = model.perform(.textDefault)
        report.expect(steps.prefix(6) == [1, 2, 3, 4, 5, 6] && topHeld && down == 5 && TextScale.shared.step == 0
                      && Shortcuts.command(for: .character("="), modifiers: .command, typing: true) == .textBigger
                      && Shortcuts.command(for: .character("0"), modifiers: .command, typing: false) == .textDefault && Shortcuts.problems().isEmpty,
                      "Cmd+=, Cmd+- and Cmd+0 change the text size", "steps \(steps.map(String.init).joined(separator: " ")), then \(down), then 0")

        model.show(.everything)
        model.open(card: id)
        try await settle(rig)
        for step in [0, TextSize.steps.upperBound] {
            // A zoom while the board is on screen, as the user does it.
            TextScale.shared.step = step
            let want = CGFloat(TextSize.points(step))
            var problems: [String] = []
            var drawn: [CGFloat] = []

            model.show(.everything)
            model.open(card: id)
            try await settle(rig)
            problems += clipped("the long card", in: window, sizes: &drawn)
            model.open(card: "size-thread")
            try await settle(rig)
            problems += clipped("Tell \(AgentName.midSentence)", in: window, sizes: &drawn)
            problems += try await listClipped(rig)
            model.openChat()
            try await settle(rig)
            problems += clipped("the chat", in: window, sizes: &drawn)
            let box = Self.views(in: window.contentView?.superview) { $0 is MessageTextView }.compactMap { ($0 as? NSTextView)?.font?.pointSize }
            let sizesRight = !drawn.isEmpty && drawn.allSatisfy { $0 == want } && box.allSatisfy { $0 == want }
            if !sizesRight { problems.append("card text drawn at \(Set(drawn).sorted()), the box at \(box), not \(want)") }
            let picture = FileManager.default.temporaryDirectory.appending(path: "chloe-text-size-\(step).png")
            model.open(card: id)
            try await settle(rig)
            try? Snapshot.save(window, to: picture)
            report.expect(problems.isEmpty, "at \(TextSize.label(step)) nothing clips",
                          problems.isEmpty ? "\(source), Tell \(AgentName.midSentence), the chat and the list lay out whole, all text at \(Int(want)) pt (\(picture.lastPathComponent))"
                                           : problems.joined(separator: "; "))
        }
    }

    /// Text runs whose frame is shorter than their text needs.
    private func clipped(_ what: String, in window: NSWindow, sizes: inout [CGFloat]) -> [String] {
        let runs = Self.views(in: window.contentView?.superview) { String(describing: type(of: $0)) == "RunTextView" }.compactMap { $0 as? NSTextView }
        var out: [String] = []
        for run in runs where run.frame.width > 20 {
            if let font = run.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, run.textStorage?.length ?? 0 > 0,
               !font.isFixedPitch, font.fontDescriptor.symbolicTraits.isDisjoint(with: [.bold]) { sizes.append(font.pointSize) }
            guard let layout = run.textLayoutManager else { continue }
            layout.ensureLayout(for: layout.documentRange)
            let needed = ceil(layout.usageBoundsForTextContainer.height)
            if run.frame.height + 1 < needed { out.append("\(what): a text run is \(Int(run.frame.height)) pt tall for \(Int(needed)) pt of text") }
        }
        if runs.isEmpty { out.append("\(what): no text drawn") }
        return out
    }

    /// Visible list rows shorter than the same list drawn fresh at this size: a row that kept
    /// its old height after a zoom clips its text.
    private func listClipped(_ rig: NativeRig) async throws -> [String] {
        let live = rig.native
        guard let board = rig.store.board else { return ["no board"] }
        let fresh = NativeBoard(placement: .offScreen, defaults: .scratch(), copy: { _ in }, openURL: { _ in })
        fresh.window.setContentSize(live.window.contentView?.frame.size ?? NSSize(width: 1280, height: 820))
        fresh.show()
        defer { fresh.window.orderOut(nil) }
        fresh.apply(board, chat: rig.store.chat)
        fresh.model.show(live.model.view)
        fresh.model.select(live.model.selection)
        for _ in 0..<8 {
            for w in [live.window, fresh.window] { (w.contentView?.superview ?? w.contentView)?.layoutSubtreeIfNeeded(); w.displayIfNeeded() }
            try await Task.sleep(for: .milliseconds(40))
        }
        func list(_ w: NSWindow) -> NSTableView? {
            Self.views(in: w.contentView?.superview) { $0 is NSTableView }.compactMap { $0 as? NSTableView }.max { $0.frame.width < $1.frame.width }
        }
        guard let a = list(live.window), let b = list(fresh.window), a.numberOfRows == b.numberOfRows else { return ["the list differs from a fresh draw"] }
        let visible = a.rows(in: a.visibleRect)
        return (visible.location..<(visible.location + visible.length)).compactMap { r in
            let (have, need) = (a.rect(ofRow: r).height, b.rect(ofRow: r).height)
            // Shorter than fresh is a clipped row. Taller is not: the fresh list, off screen,
            // may not have measured every row at the new size yet.
            return have < need - 1 ? "list row \(r) is \(Int(have)) pt, \(Int(need)) pt drawn fresh (lists \(Int(a.frame.width)) and \(Int(b.frame.width)) wide)" : nil
        }
    }

    private func settle(_ rig: NativeRig) async throws {
        for _ in 0..<8 { rig.render(); try await Task.sleep(for: .milliseconds(60)) }
    }

    static func views(in view: NSView?, where match: (NSView) -> Bool) -> [NSView] {
        guard let view else { return [] }
        return (match(view) ? [view] : []) + view.subviews.flatMap { views(in: $0, where: match) }
    }
}
