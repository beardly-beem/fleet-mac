import AppKit
import FleetAPI
import FleetModel
import Foundation
import Sandbox
import UserNotifications

/// Every way into the board opens the native window on the right place, through an app link:
/// a notification click, the menu bar's Quest log items and Open Board, the quick command's chat
/// button, and a chloe:// link from another app. Only the real install declares the chloe scheme,
/// so a link from another app never opens this check copy.
@MainActor
struct LinksCheck {
    func run(into report: inout CheckReport) async throws {
        let sandbox = try await Task.detached { try Sandbox.start() }.value
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: .sandbox(sandbox))
        let file = StateFile<Attention.Saved>(url: sandbox.root.appending(path: "links-attention.json"))
        let store = BoardStore(diff: Attention.savedDiff(file))
        let notifier = Notifier(deliver: { _ in })
        let attention = Attention(store: store, notifier: notifier, file: file)
        let menuBar = MenuBarItem(autosaveName: MenuBarItem.checkName("links"))
        let native = NativeBoard(placement: .offScreen, defaults: .scratch())
        defer {
            NSStatusBar.system.removeStatusItem(menuBar.item)
            NSApp.dockTile.badgeLabel = nil
            native.window.orderOut(nil)
            store.stop()
        }
        Wiring.connect(native: native, board: { sandbox.url }, store: store, attention: attention, notifier: notifier, menuBar: menuBar) {}
        store.start(feed: BoardFeed(client: client, fleetRoot: sandbox.root))
        try await waitUntil("the native board") { native.model.lists != nil }
        let model = native.model

        // A notification carries the link and a click opens it.
        let request = Notifier.request(for: Notice(id: "links-1", title: "t", body: "b", target: .card("fx-email-new")), sound: .coin, chime: nil)
        let link = request.content.userInfo["link"] as? String
        // As the system delegate does with a click: the target from the notice, then clicked().
        notifier.clicked(Notifier.target(from: request.content.userInfo))
        report.expect(link == "chloe://card/fx-email-new" && model.selection == .card("fx-email-new"),
                      "a notification opens its card", "link \(link ?? "none"), the board shows \(String(describing: model.selection))")

        // A click that launches the app comes before the first board. The card opens with it.
        let launching = NativeBoard(placement: .offScreen, defaults: .scratch())
        defer { launching.window.orderOut(nil) }
        let launchStore = BoardStore()
        let launchFile = StateFile<Attention.Saved>(url: sandbox.root.appending(path: "links-launch.json"))
        let launchNotifier = Notifier(deliver: { _ in })
        let launchAttention = Attention(store: launchStore, notifier: launchNotifier, file: launchFile)
        Wiring.connect(native: launching, board: { sandbox.url }, store: launchStore, attention: launchAttention,
                       notifier: launchNotifier, menuBar: menuBar) {}
        launchNotifier.clicked(Notifier.target(from: request.content.userInfo))
        let waited = launching.pending == .card("fx-email-new")
        launchStore.start(feed: BoardFeed(client: client, fleetRoot: sandbox.root))
        defer { launchStore.stop() }
        try await waitUntil("the launched board") { launching.model.lists != nil }
        report.expect(waited && launching.model.selection == .card("fx-email-new"), "a notification that launches the app opens its card",
                      "held until the first board, then the board shows \(String(describing: launching.model.selection))")
        Wiring.connect(native: native, board: { sandbox.url }, store: store, attention: attention, notifier: notifier, menuBar: menuBar) {}

        // The menu bar: a Quest log item, then Open Board leaves the place as it was.
        let quest = store.board.map { QuestLog.top($0) }?.first?.card ?? "fx-big-brief"
        menuBar.onOpenCard(quest)
        let questOpened = model.selection == .card(quest)
        menuBar.onOpenBoard()
        report.expect(questOpened && model.selection == .card(quest), "the menu bar opens a Quest log card and the board",
                      "\(quest) opened, Open Board kept it")

        // The quick command's chat button.
        let quick = QuickPanel { _, _ in }
        quick.onOpen = { native.open($0) }
        quick.openChat()
        report.expect(model.selection == .chat, "the quick command opens the chat", "the board shows \(String(describing: model.selection))")

        // A chloe:// link from another app, as macOS hands it to the app delegate.
        let delegate = AppDelegate(arguments: ["Chloe"])
        delegate.native = native
        delegate.application(NSApp, open: [URL(string: "chloe://card/fx-choice-task")!, URL(string: "https://example.com")!])
        report.expect(model.selection == .card("fx-choice-task"), "a chloe:// link opens its card", "other links are left alone")

        let plist = Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]]
        let schemes = plist?.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] } ?? []
        report.expect(schemes.isEmpty, "the check copy declares no chloe scheme, so links reach only the real app", "CFBundleURLSchemes \(schemes)")
    }
}
