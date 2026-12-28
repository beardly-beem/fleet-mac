import AppKit
import FleetModel
import FleetUI
import Foundation

/// Numbered source citations on a real card: a card from the running board with `sources`
/// (read at run time, never saved) is copied into the sandbox and opened. Every [n] with a
/// source draws as one pill with no link of its own (a link would add the text view's raw URL
/// tooltip on top of the preview), the pointer resting on a pill shows its preview
/// after about 120 ms and not before, leaving hides it, a click on the preview or the pill opens
/// the source, and none of it sets the card's text again.
@MainActor
struct CitationsCheck {
    static let cardID = ProcessInfo.processInfo.environment["CHLOE_CITE_CARD"] ?? "recall-lobby-auto-admit"

    func run(into report: inout CheckReport) async throws {
        let (data, _) = try await URLSession.shared.data(from: RealCardScrollCheck.liveBoard)
        let cards = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["cards"] as? [[String: Any]] ?? []
        guard let real = cards.first(where: { $0["id"] as? String == Self.cardID }), real["sources"] != nil else {
            throw CheckError.missing("card \(Self.cardID) with sources on the running board")
        }
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model, window = rig.native.window
        window.setContentSize(NSSize(width: 1512, height: 900))
        let card = real.filter { ["background", "found", "recommendation", "thread", "sources", "created", "source"].contains($0.key) }
        _ = try rig.sandbox.dropCard(id: Self.cardID, title: real["title"] as? String ?? Self.cardID, extra: card)
        await rig.feed.refresh()
        try await waitUntil("the card on the board") { model.lists?.card(Self.cardID) != nil }
        model.show(.everything)
        model.select(.card(Self.cardID))
        model.showInspector = true
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(20)); rig.render() }

        // What the model says should draw as pills: citations in the text runs of the card's
        // sections and of the agent's replies on it. Tables and quotes draw theirs elsewhere.
        let decoded = try JSONDecoder().decode(Card.self, from: JSONSerialization.data(withJSONObject: real))
        let detail = CardDetail(decoded, cardIDs: [])
        var blocks: [MarkdownBlock] = []
        if case .sections(let sections) = detail.body { blocks = sections.flatMap(\.blocks) }
        blocks += detail.conversation.filter(\.fromChloe).flatMap { $0.blocks(cardIDs: []) }
        let expected = blocks.flatMap { block -> [Citation] in
            switch block {
            case .paragraph(let runs), .heading(let runs): runs.compactMap(\.citation)
            case .list(_, let items): items.flatMap { $0.compactMap(\.citation) }
            case .table, .code, .quote: []
            }
        }

        let runs = LayoutCheck.views(in: window.contentView!.superview!) { $0 is NSTextView && String(describing: type(of: $0)) == "RunTextView" }
            .compactMap { $0 as? NSTextView }
        var pills: [(view: NSTextView, index: Int, citation: Citation)] = []
        for view in runs {
            guard let storage = view.textStorage else { continue }
            storage.enumerateAttribute(.citation, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                if let c = value as? Citation { pills.append((view, range.location, c)) }
            }
        }
        let plain = pills.allSatisfy { p in
            p.view.textStorage?.attribute(.attachment, at: p.index, effectiveRange: nil) != nil
                && p.view.textStorage?.attribute(.link, at: p.index, effectiveRange: nil) == nil
        }
        report.expect(!expected.isEmpty && pills.map(\.citation) == expected && plain, "each cited [n] is one pill, with no link tooltip",
                      "\(pills.count) pills for \(expected.count) citations in the text of \(Self.cardID), numbers \(Set(pills.map(\.citation.number)).sorted()), "
                      + (plain ? "none carries a link" : "a pill carries a link, so the text view adds its URL tooltip"))
        guard let pill = pills.first else { return }
        let run = pill.view

        let preview = CitationPreview.shared
        let sets = TextRunUpdates.textSets
        func move(to point: NSPoint) {
            let inWindow = run.convert(point, to: nil)
            if let e = NSEvent.mouseEvent(with: .mouseMoved, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                run.mouseMoved(with: e)
            }
        }
        let onScreen = run.firstRect(forCharacterRange: NSRange(location: pill.index, length: 1), actualRange: nil)
        let rect = run.convert(window.convertFromScreen(onScreen), from: nil)
        let center = NSPoint(x: rect.midX, y: rect.midY)

        let moved = ContinuousClock.now
        move(to: center)
        try await Task.sleep(for: .milliseconds(60))
        let early = preview.shown
        try? await waitUntil("the preview", timeout: .seconds(1)) { preview.shown != nil }
        let after = Int(moved.duration(to: .now) / .milliseconds(1))
        let panel = preview.panel
        let offDisplays = NSScreen.screens.allSatisfy { !($0.frame.intersects(panel?.frame ?? .zero)) }
        report.expect(early == nil && preview.shown == pill.citation && panel?.isVisible == true && offDisplays,
                      "resting on a pill shows its preview after about 120 ms",
                      "hidden at 60 ms, shown by \(after) ms: [\(pill.citation.number)] \(pill.citation.site), \(Int(panel?.frame.width ?? 0))x\(Int(panel?.frame.height ?? 0)) pt, off every display")

        move(to: NSPoint(x: center.x + 0.5, y: center.y))
        try await Task.sleep(for: .milliseconds(250))
        let stayed = preview.shown == pill.citation
        move(to: NSPoint(x: 1, y: 1))
        try? await waitUntil("the preview hides", timeout: .seconds(1)) { preview.shown == nil }
        report.expect(stayed && preview.shown == nil && panel?.isVisible == false, "moving within the pill keeps the preview, leaving hides it",
                      stayed ? "hidden after the pointer left" : "the preview went away while the pointer was still on the pill")

        move(to: center)
        try? await waitUntil("the preview again", timeout: .seconds(1)) { preview.shown != nil }
        let opened = rig.opened.count
        if let panel, let content = panel.contentView {
            let at = NSPoint(x: content.bounds.midX, y: content.bounds.midY)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    panel.sendEvent(e)
                }
            }
        }
        try? await waitUntil("the source opens", timeout: .seconds(1)) { rig.opened.count > opened }
        report.expect(rig.opened.last?.absoluteString == pill.citation.url && preview.shown == nil, "a click on the preview opens the source",
                      "the default browser got \(rig.opened.count > opened ? rig.opened.last!.absoluteString : "nothing")")

        let before = rig.opened.count
        // A mouse down on the pill. Sent to the text view itself: the check's window is never key,
        // and AppKit spends a first click on an inactive window activating it.
        if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: run.convert(center, to: nil), modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            run.mouseDown(with: down)
        }
        try? await waitUntil("the pill opens its source", timeout: .seconds(1)) { rig.opened.count > before }
        report.expect(rig.opened.count == before + 1 && rig.opened.last?.absoluteString == pill.citation.url, "a click on the pill opens the source",
                      "a mouse down on the pill sent \(rig.opened.count > before ? rig.opened.last!.absoluteString : "nothing") to the default browser")

        for _ in 0..<5 { rig.render(); try await Task.sleep(for: .milliseconds(30)) }
        report.expect(TextRunUpdates.textSets == sets, "hovering never sets the card's text again",
                      "\(TextRunUpdates.textSets - sets) text sets while hovering and clicking")
    }
}
