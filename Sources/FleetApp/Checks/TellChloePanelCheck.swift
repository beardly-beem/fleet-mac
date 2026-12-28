import AppKit
import FleetModel
import FleetUI
import Foundation

/// The Tell panel looks like the sidebar, with its header in the title bar's band. It opens again
/// at the width the user last dragged it to, also after a relaunch, and a width the layout
/// passes through is never kept.
@MainActor
struct TellChloePanelCheck {
    func run(into report: inout CheckReport) async throws {
        // Settings of its own: other check runs clear the shared ones at any time.
        Self.defaults.removePersistentDomain(forName: Self.suite)
        let rig = try await NativeRig(web: false, defaults: Self.defaults)
        defer { rig.stop() }
        let model = rig.model, window = rig.native.window
        // Wide enough that the columns leave the Tell panel room for any width it may take.
        window.setContentSize(NSSize(width: 1700, height: 900))
        model.open(card: "fx-slack-thread")
        try await settle(rig)

        // The look, from a picture of the window: the Tell panel is the sidebar's mirror image. Each
        // sample on the sidebar (its glass, the gutter outside its edges, the first point inside
        // them and along its top corner) has the same tone at the same place mirrored on Tell
        // the agent. Then its title and close button sit level with the window buttons and the
        // sidebar button, in the title bar's band, and a click on the close button reaches it.
        let image = try Snapshot.image(window)
        let scale = CGFloat(image.width) / window.frame.width
        let bitmap = NSBitmapImageRep(cgImage: image)
        func gray(_ x: CGFloat, _ y: CGFloat) -> Int {
            Int((bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.deviceGray)?.whiteComponent ?? 0) * 255)
        }
        let w = window.frame.width, h = window.frame.height, inset = BoardLayout.panelInset
        let side = TellChloePanelCheck.sidebarRight(window)
        // (name, a point on the sidebar as x from the window's left edge and y from its top).
        var samples: [(String, CGFloat, CGFloat)] = [
            ("glass", side / 2, h / 2), ("side gutter", inset / 2, h / 2), ("side edge", inset + 1, h / 2),
            ("top gutter", side / 2, inset / 2), ("top edge", side / 2, inset + 1),
            ("bottom gutter", side / 2, h - inset / 2), ("bottom edge", side / 2, h - inset - 1),
        ]
        for i in 0..<8 {
            let d = inset + CGFloat(i) * 1.5
            samples.append(("corner \(i)", d, d))
        }
        let pairs = samples.map { (name: $0.0, sidebar: gray($0.1, $0.2), panel: gray(w - $0.1, $0.2)) }
        let differ = pairs.filter { abs($0.sidebar - $0.panel) > 2 }
        let picture = FileManager.default.temporaryDirectory.appending(path: "chloe-tell-chloe-panel.png")
        try? Snapshot.write(image, to: picture)
        report.expect(side > 0 && pairs[0].sidebar != pairs[1].sidebar && differ.isEmpty,
                      "Tell \(AgentName.midSentence) has the sidebar's glass, tone, inset and corner",
                      "sidebar/Tell \(AgentName.midSentence): " + pairs.prefix(7).map { "\($0.name) \($0.sidebar)/\($0.panel)" }.joined(separator: ", ")
                      + (differ.isEmpty ? ", and the corner" : "; differ at " + differ.map(\.name).joined(separator: ", ")) + " (\(picture.lastPathComponent))")

        // The system's own inspector glass draws a bright line down the pane's leading edge on
        // a real display and takes the fill from any glass inside it, so none may be showing.
        let systemGlass = Self.pane(in: window)?.view.subviews.filter { $0 is NSGlassEffectView && !$0.isHidden }.count
        report.expect(systemGlass == 0, "The system's inspector glass is hidden under Tell \(AgentName.midSentence)",
                      systemGlass.map { "\($0) showing in the pane" } ?? "no pane found")

        // Rows of the title bar band where the picture is brighter than the glass, in a column
        // span: where text or a symbol draws. Their middle is the drawing's middle.
        func middle(_ xs: ClosedRange<CGFloat>) -> CGFloat? {
            let glass = gray(xs.lowerBound, h / 2)
            let rows = stride(from: inset + 2, to: 60, by: 0.5).filter { y in stride(from: xs.lowerBound, through: xs.upperBound, by: 1).contains { gray($0, y) > glass + 40 } }
            return rows.first.map { ($0 + rows.last!) / 2 }
        }
        let paneLeft = Self.pane(in: window).map { $0.view.convert($0.view.bounds, to: nil).minX } ?? w
        let buttons = window.standardWindowButton(.closeButton).map { h - $0.convert($0.bounds, to: nil).midY } ?? 0
        let title = middle(paneLeft + 12...paneLeft + 100), close = middle(w - inset - 36...w - inset - 8)
        // A click where the close button draws, played into the window as the card id check's
        // is (the mouse up waits in the queue to end the button's tracking), hides the Tell panel.
        let at = NSPoint(x: w - inset - 22, y: h - (close ?? 0))
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        if let up = event(.leftMouseUp), let down = event(.leftMouseDown) {
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(down)
        }
        try await settle(rig)
        let hidden = !model.inspectorAvailable
        model.showInspector = true
        try await settle(rig)
        report.expect(title.map { abs($0 - buttons) <= 2 } == true && close.map { abs($0 - buttons) <= 2 } == true && hidden,
                      "Tell \(AgentName.midSentence)'s title and close button sit level with the sidebar's top row, and a click on the close button hides it",
                      "middles from the window's top: the window buttons \(buttons), the title \(title.map { "\($0)" } ?? "not found"), "
                      + "the close button \(close.map { "\($0)" } ?? "not found"); a click on it "
                      + (hidden ? "hides Tell \(AgentName.midSentence)" : "leaves Tell \(AgentName.midSentence) open"))

        // The box: one line tall with nothing typed (no placeholder to wrap), and a click
        // anywhere in its text row, past the end of the text too, lands on the text view, which
        // takes the cursor on a click as any text view does. (A click on its padding goes
        // through a SwiftUI tap, and clicks sent to a check window reach neither, so where
        // the click lands is what is checked.)
        guard let field = TextSizeCheck.views(in: window.contentView, where: { $0 is MessageTextView }).first(where: { $0.convert($0.bounds, to: nil).minX > w / 2 }),
              let scroll = field.enclosingScrollView else {
            throw CheckError.missing("Tell \(AgentName.midSentence)'s box")
        }
        let row = scroll.convert(scroll.bounds, to: nil)
        model.actions.setText("Thanks", for: .card("fx-slack-thread"))
        try await settle(rig)
        let typed = scroll.convert(scroll.bounds, to: nil).height
        // Hit testing starts at the frame view, in window points: the right end, past "Thanks".
        let pastText = window.contentView?.superview?.hitTest(NSPoint(x: row.maxX - 4, y: row.midY))
        model.actions.setText("", for: .card("fx-slack-thread"))
        try await settle(rig)
        let empty = window.contentView?.superview?.hitTest(NSPoint(x: row.maxX - 4, y: row.midY))
        report.expect(abs(row.height - typed) < 1 && row.height < 40 && pastText === field && empty === field,
                      "Tell \(AgentName.midSentence)'s box is one line tall and a click anywhere in it reaches the text",
                      "the empty box is \(Int(row.height)) pt tall, \(Int(typed)) with a word typed; a click at its right end lands on "
                      + "\(empty.map { "\(type(of: $0))" } ?? "nothing") when empty, \(pastText.map { "\(type(of: $0))" } ?? "nothing") past a word")

        try await width(rig, into: &report)
        try await slide(rig, into: &report)
    }

    /// The title bar pill moves with the Tell panel's edge at every frame of its slide shut and open,
    /// never ahead of it. Needs an awake display: with none, AppKit runs no slide at all.
    private func slide(_ rig: NativeRig, into report: inout CheckReport) async throws {
        let model = rig.model, window = rig.native.window
        var details: [String] = []
        var ok = true
        for (step, act) in [("shut", { model.hideTellChloe() }), ("open", { model.showInspector = true })] {
            act()
            var widths: [Int] = [], worst: CGFloat = 0
            let start = Date()
            while Date().timeIntervalSince(start) < 0.8 {
                rig.render()
                if let pane = Self.pane(in: window)?.view {
                    let edge = pane.isHidden ? 0 : pane.frame.width
                    worst = max(worst, abs(model.inspectorWidth - edge))
                    if let pill = NativeKeysCheck.statusPillFrame(in: window, clear: model.inspectorWidth) {
                        worst = max(worst, abs(window.frame.width - edge - pill.maxX) - 24)
                    }
                    if widths.last != Int(edge) { widths.append(Int(edge)) }
                }
                try await Task.sleep(for: .milliseconds(8))
            }
            ok = ok && widths.count >= 4 && worst < 2
            details.append("\(step): the edge passed \(widths.map(String.init).joined(separator: " ")), the pill off it by \(Int(worst)) pt at most")
        }
        report.expect(ok, "The title bar pill slides with Tell \(AgentName.midSentence), in the same animation", details.joined(separator: "; "))
    }

    /// The width: a drag of the left edge moves the column and is kept, the title bar pill
    /// follows it and settles, layout passes never change the kept width, and a relaunch opens at
    /// it. The drag is played as AppKit plays it: the divider moves with the mouse button down.
    private func width(_ rig: NativeRig, into report: inout CheckReport) async throws {
        let model = rig.model, window = rig.native.window
        window.setContentSize(NSSize(width: 2200, height: 900))
        model.showInspector = true
        try await settle(rig)
        let pane = { TellChloePanelCheck.pane(in: window) }
        guard let split = pane()?.split, let start = pane()?.view.frame.width else { throw CheckError.missing("Tell \(AgentName.midSentence)'s pane") }

        rig.native.mouseIsDown = { true }
        split.setPosition(split.bounds.width - start - 130, ofDividerAt: split.arrangedSubviews.count - 2)
        rig.native.mouseIsDown = { false }
        var pill: [CGFloat] = []
        for _ in 0..<15 { rig.render(); try await Task.sleep(for: .milliseconds(60)); pill.append(model.inspectorWidth) }
        let dragged = pane()?.view.frame.width ?? 0
        let settled = Set(pill.suffix(10)).count == 1 && abs(model.inspectorWidth - dragged) < 1
        report.expect(abs(dragged - start - 130) < 2 && abs(model.tellChloeWidth - dragged) < 1 && settled,
                      "A drag of Tell \(AgentName.midSentence)'s left edge widens it, and the title bar pill follows and settles",
                      "\(Int(start)) to \(Int(dragged)) pt, kept \(Int(model.tellChloeWidth)); the pill's clearance over 15 frames: "
                      + pill.map { "\(Int($0))" }.joined(separator: " "))

        model.hideTellChloe()
        try await settle(rig)
        _ = model.perform(.replyToChloe)
        try await settle(rig)
        let reopened = pane()?.view.frame.width ?? 0

        // Layout passes, with no drag: a narrow window, a wide one, the panel sliding in.
        window.setContentSize(NSSize(width: 1100, height: 900))
        try await settle(rig)
        window.setContentSize(NSSize(width: 2200, height: 900))
        model.hideTellChloe()
        try await settle(rig)
        _ = model.perform(.replyToChloe)
        try await settle(rig)
        let saved = Self.defaults.double(forKey: NativeBoard.tellChloeWidthKey)

        // A relaunch: a new board on the same saved settings.
        let again = NativeBoard(placement: .offScreen, defaults: Self.defaults, copy: { _ in }, openURL: { _ in })
        again.window.setContentSize(NSSize(width: 2200, height: 900))
        again.show()
        defer { again.window.orderOut(nil) }
        if let board = rig.store.board { again.apply(board, chat: rig.store.chat) }
        again.model.open(card: "fx-slack-thread")
        again.model.showInspector = true
        for _ in 0..<10 { (again.window.contentView?.superview)?.layoutSubtreeIfNeeded(); again.window.displayIfNeeded(); try await Task.sleep(for: .milliseconds(60)) }
        let relaunched = TellChloePanelCheck.pane(in: again.window)?.view.frame.width ?? 0
        report.expect(abs(reopened - dragged) < 1 && abs(saved - dragged) < 1 && abs(relaunched - dragged) < 1,
                      "Tell \(AgentName.midSentence) opens at the width the user dragged it to, also after a relaunch",
                      "dragged to \(Int(dragged)), reopens at \(Int(reopened)), \(Int(saved)) saved after a narrow and a wide window "
                      + "and a reopen, a relaunch opens at \(Int(relaunched))")
    }

    /// The Tell panel's pane in a window, with the split view that holds it.
    static func pane(in window: NSWindow) -> (split: NSSplitView, view: NSView)? {
        for case let split as NSSplitView in TextSizeCheck.views(in: window.contentView, where: { $0 is NSSplitView }) {
            if let view = NativeBoard.tellChloePane(split) { return (split, view) }
        }
        return nil
    }

    private static let suite = "chloe-checks-tell-chloe"
    private static var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    /// The right edge of the sidebar, or 0.
    static func sidebarRight(_ window: NSWindow) -> CGFloat {
        TextSizeCheck.views(in: window.contentView) { "\(type(of: $0))".contains("SidebarStyleContext") }.first.map { $0.convert($0.bounds, to: nil).maxX } ?? 0
    }

    private func settle(_ rig: NativeRig) async throws {
        for _ in 0..<10 { rig.render(); try await Task.sleep(for: .milliseconds(60)) }
    }
}
