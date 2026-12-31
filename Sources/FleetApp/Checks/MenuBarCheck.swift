import AppKit
import FleetAPI
import FleetModel
import Sandbox

/// The unseen count, the Dock badge, the Quest log menu and the menu bar picture against a
/// sandbox server. The Dock badge, the menu bar count and the title bar bell show one number at
/// every step. Notices go to a recorder, so nothing is posted.
@MainActor
struct MenuBarCheck {
    func run(into report: inout CheckReport) async throws {
        let sandbox = try await Task.detached { try Sandbox.start() }.value
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: .sandbox(sandbox))
        let file = StateFile<Attention.Saved>(url: sandbox.root.appending(path: "app-attention.json"))
        let store = BoardStore(diff: Attention.savedDiff(file))
        let notifier = Notifier(deliver: { _ in })
        let attention = Attention(store: store, notifier: notifier, file: file)
        let menuBar = MenuBarItem(autosaveName: MenuBarItem.checkName("menubar"))
        defer {
            NSStatusBar.system.removeStatusItem(menuBar.item)
            NSApp.dockTile.badgeLabel = nil
        }
        let native = NativeBoard(placement: .offScreen, defaults: .scratch())
        defer { native.window.orderOut(nil) }
        Wiring.connect(native: native, board: { sandbox.url }, store: store, attention: attention, notifier: notifier, menuBar: menuBar) {}
        let feed = BoardFeed(client: client, fleetRoot: sandbox.root)
        store.start(feed: feed)
        defer { store.stop() }
        try await waitUntil("first fetch") { store.board != nil }
        try await Task.sleep(for: .milliseconds(500))
        // The bell's count on the title bar against the Dock and the menu bar, at each step.
        var compared: [String] = [], mismatched: [String] = []
        func compare(_ step: String) {
            let bell = native.model.needsYou.count
            let dock = NSApp.dockTile.badgeLabel ?? "none", label = menuBar.item.button?.accessibilityLabel() ?? ""
            let want = Unseen.badge(bell) ?? "none", wantLabel = bell == 0 ? AgentName.current : "\(AgentName.current), \(bell) need you"
            compared.append("\(step) \(bell)")
            if dock != want || label != wantLabel { mismatched.append("\(step): bell \(bell), Dock \(dock), menu bar \"\(label)\"") }
        }
        compare("start")
        let waiting = native.model.needsYou.count
        report.expect(attention.unseen.count == 0, "starts at zero", "count \(attention.unseen.count) for what was already on the board")

        try sandbox.dropCard(id: "mb-a", title: "First new card")
        try await waitUntil("count of 1") { attention.unseen.count == 1 }
        try sandbox.dropCard(id: "mb-b", title: "Second new card")
        try sandbox.appendChat(["id": "mb-chat", "at": Date().formatted(.iso8601), "from": "chloe", "text": "A reply", "files": []])
        try await waitUntil("count of 3") { attention.unseen.count == 3 }
        compare("three new")
        let label = menuBar.item.button?.accessibilityLabel() ?? ""
        report.expect(NSApp.dockTile.badgeLabel == "\(waiting + 3)" && label == "\(AgentName.current), \(waiting + 3) need you", "count goes up",
                      "two new cards and a chat reply on top of \(waiting) waiting: menu bar \"\(label)\", Dock badge \(NSApp.dockTile.badgeLabel ?? "none")")

        // The menu lists what the count is, newest first, and a pick opens it.
        guard let menu = menuBar.item.menu else { throw CheckError.timedOut("menu") }
        menuBar.menuNeedsUpdate(menu)
        let top = menu.items.prefix(4).map { [$0.title, $0.subtitle].compactMap { $0 }.joined(separator: " / ") }
        report.expect(top == ["Needs you", "A reply / \(AgentName.current) in chat", "Second new card / New card", "First new card / New card"],
                      "the menu lists what needs the user, newest first", top.joined(separator: "; "))
        menu.performActionForItem(at: 2)
        let pickedCard = native.model.selection
        compare("picked one")
        menuBar.menuNeedsUpdate(menu)
        let afterPick = menu.items.prefix(3).map(\.title)
        report.expect(pickedCard == .card("mb-b") && afterPick == ["Needs you", "A reply", "First new card"],
                      "picking one opens it and leaves the list",
                      "opened \(pickedCard.map { "\($0)" } ?? "nothing"), the list now \(afterPick)")
        if let chatIndex = menu.items.firstIndex(where: { $0.title == "A reply" }) {
            menu.performActionForItem(at: chatIndex)
            report.expect(native.model.selection == .chat, "picking a chat reply opens the chat",
                          "the board shows \(native.model.selection.map { "\($0)" } ?? "nothing")")
        }
        // Back to three unseen for the steps below, with a card on screen.
        native.open(.card("mb-a"))
        try sandbox.dropCard(id: "mb-b2", title: "Third new card")
        try sandbox.dropCard(id: "mb-b3", title: "Fourth new card")
        try sandbox.appendChat(["id": "mb-chat-b", "at": Date().formatted(.iso8601), "from": "chloe", "text": "One more", "files": []])
        try await waitUntil("count of 3 again") { attention.unseen.count == 3 }

        let relaunched = Attention(store: BoardStore(diff: Attention.savedDiff(file)), notifier: notifier, file: file)
        report.expect(relaunched.unseen.count == 3, "relaunch keeps the count", "saved count \(relaunched.unseen.count)")

        var steps: [String] = []
        for target in [BoardTarget.card("mb-b2"), .chat, .card("mb-b3")] {
            native.open(target)
            try? await waitUntil("count after opening \(target)", timeout: .seconds(3)) {
                attention.unseen.count == 2 - steps.count
            }
            steps.append("\(target) leaves \(attention.unseen.count)")
            compare("opened \(target)")
        }
        report.expect(attention.unseen.count == 0 && NSApp.dockTile.badgeLabel == Unseen.badge(waiting), "count clears when opened",
                      "\(steps.joined(separator: ", ")), Dock badge \(NSApp.dockTile.badgeLabel ?? "none")")

        attention.showing = { .chat }
        try sandbox.appendChat(["id": "mb-chat-2", "at": Date().formatted(.iso8601), "from": "chloe", "text": "Another", "files": []])
        try await waitUntil("second chat fetched") { store.chat.contains { $0.id == "mb-chat-2" } }
        report.expect(attention.unseen.count == 0, "a reply in the open chat is seen", "count \(attention.unseen.count) with the chat on screen")
        compare("reply in the open chat")
        report.expect(mismatched.isEmpty && compared.count >= 7, "the Dock badge, the menu bar and the bell always match",
                      mismatched.isEmpty ? "one count at every step: \(compared.joined(separator: ", "))" : mismatched.joined(separator: "; "))

        menuBar.menuNeedsUpdate(menu)
        let titles = menu.items.map(\.title).filter { !$0.isEmpty }
        // With nothing unseen, the cards that still wait on the user lead, as the title bar bell lists them.
        let waitingTitles = attention.needsYou().prefix(5).map(\.title)
        let quest = titles.drop { $0 != "Quest log" }
        report.expect(titles.first == "Needs you" && Array(titles.dropFirst().prefix(waitingTitles.count)) == waitingTitles && !waitingTitles.isEmpty
                      && Array(quest.prefix(4)) == ["Quest log", "Reply to Dana", "Approve the plan", "Read the brief"]
                      && titles.suffix(3) == ["Ask \(AgentName.midSentence)…", "Open Board", "Quit Fleet"],
                      "menu lists what waits on the user, then the Quest log", "\(titles)")
        if let index = menu.items.firstIndex(where: { $0.title == "Approve the plan" }) {
            menu.performActionForItem(at: index)
            let selected = native.model.selection
            report.expect(selected == .card("fx-choice-task"), "picking a Quest log item opens it",
                          "native board selected \(selected.map { "\($0)" } ?? "nothing")")
        }

        report.expect(try saveIcon(menuBar), "icon is crisp", "drawn at 36 by 36 pixels for an 18 point Retina menu bar, full color")
    }

    /// Renders the menu bar picture at 2x on the dark menu bar color, as macOS does on Retina,
    /// and saves it for a look. Returns whether the bitmap has the full Retina pixel size.
    private func saveIcon(_ menuBar: MenuBarItem) throws -> Bool {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: ".build/check-app")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var ok = true
        for (name, badge) in [("menubar-zero", nil), ("menubar-3", "3"), ("menubar-12", "12")] as [(String, String?)] {
            let image = MenuBarImage.make(avatar: BundleImages.avatar, badge: badge)
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 36, bitsPerSample: 8,
                                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                             bytesPerRow: 0, bitsPerPixel: 0) else { return false }
            rep.size = MenuBarImage.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor(white: 0.12, alpha: 1).setFill()
            NSRect(origin: .zero, size: MenuBarImage.size).fill()
            image.draw(in: NSRect(origin: .zero, size: MenuBarImage.size))
            NSGraphicsContext.restoreGraphicsState()
            try rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
            ok = ok && rep.pixelsWide == 36 && !image.isTemplate
        }
        return ok
    }
}
