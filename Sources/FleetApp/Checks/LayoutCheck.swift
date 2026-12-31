import AppKit
import FleetModel
import FleetUI

/// The board's layout: the sidebar's toggle folds it to a rail of icons and back. Saves
/// pictures of the floating detail panel and the rail to docs/screens/layout.
@MainActor
struct LayoutCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        let window = rig.native.window
        let shots = URL(fileURLWithPath: "docs/screens/layout")
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        model.open(card: "fx-big-brief")
        try await settle(rig)

        // The panel is checked by eye in this picture: inset, rounded, a hairline edge.
        try Snapshot.save(window, to: shots.appending(path: "after-panel.png"))

        // The panel has no fill of its own and only the hairline as its edge: at mid height,
        // inside each side edge it has the tone just outside it, and the edge is at most the
        // hairline's step brighter. Glass filled it lighter and, on a real display, lit its rim.
        guard let split = Self.views(in: window.contentView!, where: { ($0 as? NSSplitView).flatMap(NativeBoard.tellChloePane) != nil }).first as? NSSplitView,
              let pane = NativeBoard.tellChloePane(split) else { throw CheckError.missing("the detail's split view") }
        let image = try Snapshot.image(window)
        let bitmap = NSBitmapImageRep(cgImage: image), scale = CGFloat(image.width) / window.frame.width
        func gray(_ x: CGFloat) -> Int {
            let y = window.frame.height / 2
            return Int((bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.deviceGray)?.whiteComponent ?? 0) * 255)
        }
        let splitFrame = split.convert(split.bounds, to: nil)
        let paneLeft = pane.isHidden ? splitFrame.maxX : pane.convert(pane.bounds, to: nil).minX
        let panelLeft = splitFrame.minX + BoardLayout.panelInset, panelRight = paneLeft - BoardLayout.panelInset
        // Outside, on the edge and inside (clear of the scroll bar), left side then right.
        let sides: [[Int]] = [[gray(panelLeft - 4), gray(panelLeft + 0.5), gray(panelLeft + 20)],
                              [gray(panelRight + 4), gray(panelRight - 0.5), gray(panelRight - 20)]]
        let faint = sides.allSatisfy { side in abs(side[2] - side[0]) <= 3 && side[1] - side[0] <= 16 }
        report.expect(faint, "the detail panel's edge is only the faint hairline, with no glass fill or rim",
                      sides.map { "outside \($0[0]), edge \($0[1]), inside \($0[2])" }.joined(separator: "; "))

        // The rail: the sidebar's own toggle folds it, and again unfolds it.
        func sidebarWidth() -> CGFloat {
            Self.views(in: window.contentView!) { "\(type(of: $0))".contains("SidebarStyleContext") }.first?.frame.width ?? -1
        }
        // First what the Tell panel does on its own: open in a window this narrow it folds the
        // sidebar, and closing it unfolds the sidebar again. The user's own fold is untouched.
        let narrow = window.frame.width < BoardLayout.narrowWindow, open = model.inspectorAvailable
        let beside = sidebarWidth()
        model.showInspector = false
        try? await waitUntil("the full sidebar", timeout: .seconds(4)) { rig.render(); return sidebarWidth() > 150 }
        try await settle(rig)
        let full = sidebarWidth()
        report.expect(narrow && open && beside < 100 && full >= 200 && !model.sidebarRail,
                      "in a narrow window the sidebar is a rail while Tell \(AgentName.midSentence) is open, and full again when it closes",
                      "window \(Int(window.frame.width)) pt wide, sidebar \(Int(beside)) pt beside Tell \(AgentName.midSentence), \(Int(full)) pt without it")
        // As the toolbar button and Ctrl+Cmd+S do.
        func toggle() { model.perform(.toggleSidebar) }
        toggle()
        try? await waitUntil("the rail", timeout: .seconds(4)) { rig.render(); return model.sidebarRail && sidebarWidth() < 100 }
        try await settle(rig)
        let rail = sidebarWidth()
        try Snapshot.save(window, to: shots.appending(path: "after-rail.png"))
        let picked = model.view
        toggle()
        try? await waitUntil("the full sidebar", timeout: .seconds(4)) { rig.render(); return !model.sidebarRail && sidebarWidth() > 150 }
        try await settle(rig)
        let back = sidebarWidth()
        report.expect(model.sidebarRail == false && rail < full - 60 && full >= 200 && abs(back - full) < 2 && model.view == picked,
                      "the sidebar toggle folds it to a rail of icons and back",
                      "full \(Int(full)), rail \(Int(rail)), unfolded \(Int(back)) points wide, folded now \(model.sidebarRail)")

        // The two title bar pills are the same height: the toolbar's glass around Back and
        // Forward on the left, and the status pill (Live, the ring, the bell, chat) on the right.
        let items = (window.toolbar?.items ?? []).compactMap { item -> NSRect? in
            guard let v = item.view, v.window != nil else { return nil }
            return v.convert(v.bounds, to: nil)
        }
        let left = items.filter { $0.width < 60 && $0.height > 30 }.map(\.height).max() ?? -1
        let right = items.max { $0.maxX < $1.maxX }
        report.expect(right.map { abs($0.height - left) < 1 && abs($0.midY - (items.first { $0.height == left }?.midY ?? -1)) < 1 } ?? false,
                      "the right title bar pill is as tall as the left one",
                      "left \(Int(left)) pt, right \(right.map { "\(Int($0.height)) pt" } ?? "missing"), centered on the same line")

    }

    private func settle(_ rig: NativeRig) async throws {
        for _ in 0..<10 { rig.render(); try await Task.sleep(for: .milliseconds(60)) }
    }

    static func views(in view: NSView, where match: (NSView) -> Bool) -> [NSView] {
        (match(view) ? [view] : []) + view.subviews.flatMap { views(in: $0, where: match) }
    }
}
