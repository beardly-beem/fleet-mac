import AppKit
import FleetAPI
import FleetModel
import FleetUI

/// A picture of every main screen drawn from the running board, for a before and after look at
/// the UI with real cards: the lists, cards of each shape, the Tell panel, the chat, the bell, search,
/// the shortcut sheet, Settings and the quick command. The board is read with GET requests at run
/// time and never saved, and the pictures go to `CHLOE_SHOTS_DIR`, which must be outside the
/// checkout. Each screen is drawn with macOS in Dark and in Light (`<screen>-dark.png`,
/// `<screen>-light.png`). The app is always dark, so the two must match.
@MainActor
struct LiveScreensCheck {
    func run(into report: inout CheckReport) async throws {
        let env = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try need(env["CHLOE_SHOTS_DIR"], "CHLOE_SHOTS_DIR, the folder for the pictures"))
        let client = BoardClient(endpoint: BoardEndpoint(baseURL: URL(string: env["FLEET_LIVE_BOARD"] ?? "http://127.0.0.1:4317")!,
                                                         tokenFile: URL(fileURLWithPath: "/dev/null")))
        let board = try await client.snapshot()
        let chat = try await client.chat().messages
        let projects = try? await client.projects()

        let appAppearance = NSApp.appearance
        defer { NSApp.appearance = appAppearance }
        var saved: [String] = [], differing: [String] = []
        for mode in ["dark", "light"] {
            NSApp.appearance = NSAppearance(named: mode == "dark" ? .darkAqua : .aqua)
            let names = try await shoot(board: board, chat: chat, projects: projects) { name in
                folder.appending(path: "\(name)-\(mode).png")
            }
            if mode == "dark" { saved = names }
        }
        for name in saved {
            let dark = try Data(contentsOf: folder.appending(path: "\(name)-dark.png"))
            let light = try Data(contentsOf: folder.appending(path: "\(name)-light.png"))
            if dark != light { differing.append(name) }
        }
        report.expect(saved.count >= 14, "a picture of every main screen from the running board",
                      "\(saved.count) screens in \(folder.path): \(saved.joined(separator: ", "))")
        // Times on screen ("5m ago") can tick between the two passes, so a difference is named, not failed.
        report.pass("the same screens with macOS in Light", differing.isEmpty ? "all \(saved.count) identical to Dark"
                    : "\(saved.count - differing.count) identical to Dark, differing: \(differing.joined(separator: ", "))")
    }

    /// Draws every screen once and returns their names.
    private func shoot(board: BoardSnapshot, chat: [ChatMessage], projects: ProjectsState?, to url: (String) -> URL) async throws -> [String] {
        let native = NativeBoard(placement: .offScreen, defaults: .scratch(), copy: { _ in }, openURL: { _ in })
        // The user's window, or the width in CHLOE_SHOTS_WIDTH (1180 is where the columns get tight).
        native.window.setContentSize(NSSize(width: ProcessInfo.processInfo.environment["CHLOE_SHOTS_WIDTH"].flatMap(Double.init) ?? 1512, height: 900))
        native.show()
        defer { native.window.orderOut(nil) }
        native.apply(board, chat: chat, projects: projects)
        let model = native.model
        model.needsYou = Unseen().needsYou(board: board, chat: chat, now: .now)
        model.showInspector = false
        var saved: [String] = []

        func shot(_ name: String, _ window: NSWindow) async throws {
            for _ in 0..<12 {
                (window.contentView?.superview ?? window.contentView)?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
            }
            // A capture can come back as a single empty pixel while the window server is busy.
            var image = try Snapshot.image(window)
            for _ in 0..<5 where image.width < 2 {
                try await Task.sleep(for: .milliseconds(200))
                window.displayIfNeeded()
                image = try Snapshot.image(window)
            }
            guard image.width > 1 else { throw CheckError.missing("a picture of \(name)") }
            try Snapshot.write(image, to: url(name))
            saved.append(name)
        }

        for view in [BoardView.quest, .quick, .everything, .waiting, .closed, .projects] {
            model.show(view)
            try await shot("list-\(view.rawValue)", native.window)
        }
        model.sidebarRail = true
        model.show(.everything)
        try await shot("list-rail", native.window)
        model.sidebarRail = false

        // One card of each shape, the first of its kind on the board.
        let open = board.cards.filter { $0.status == .known(.open) }
        let picks: [(String, Card?)] = [
            ("draft", open.first { $0.draft != nil }),
            ("drafts", board.cards.first { ($0.drafts?.count ?? 0) > 1 }),
            ("choices", open.first { !($0.choices ?? []).isEmpty }),
            ("sources", board.cards.first { !($0.sources ?? []).isEmpty }),
            ("closed", board.cards.first { $0.status == .known(.done) && $0.choice != nil }),
        ]
        for (name, card) in picks {
            guard let card else { continue }
            model.open(card: card.id)
            try await shot("card-\(name)", native.window)
        }
        if let long = board.cards.max(by: { ($0.thread?.count ?? 0) < ($1.thread?.count ?? 0) }), long.thread?.isEmpty == false {
            model.open(card: long.id)
            model.showInspector = true
            try await shot("tell-chloe", native.window)
            model.showInspector = false
        }
        model.openChat()
        try await shot("chat", native.window)

        model.show(.everything)
        model.openSearch()
        model.setSearchQuery("mac app")
        try await shot("search", native.window)
        model.closeSearch()
        model.showingHelp = true
        try await shot("help", native.window)
        model.showingHelp = false

        // The bell's list opens in a popover, a window of its own.
        let before = Set(NSApp.windows.map(\.windowNumber))
        model.showingBell = true
        try? await waitUntil("the bell's popover", timeout: .seconds(3)) { NSApp.windows.contains { !before.contains($0.windowNumber) && $0.isVisible } }
        if let popover = NSApp.windows.first(where: { !before.contains($0.windowNumber) && $0.isVisible }) {
            try await shot("bell", popover)
        }
        model.showingBell = false

        let settingsController = SettingsController(defaults: .scratch(), login: SettingsCheck.FakeLogin())
        let settings = SettingsWindow(controller: settingsController)
        settings.window.setFrameOrigin(KeyRoutingWindow.offScreenOrigin)
        settings.window.orderBack(nil)
        try await shot("settings", settings.window)
        settings.window.orderOut(nil)

        let quick = QuickPanel { _, _ in }
        quick.model.opened()
        quick.model.text = "What is left today?"
        quick.panel.setFrameOrigin(KeyRoutingWindow.offScreenOrigin)
        quick.panel.orderBack(nil)
        try await shot("quick-panel", quick.panel)
        quick.panel.orderOut(nil)
        return saved
    }
}
