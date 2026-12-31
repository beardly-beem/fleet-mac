import AppKit
import Carbon.HIToolbox
import FleetAPI
import FleetModel
import FleetUI
import Foundation
import Sandbox
import UserNotifications

/// Every setting takes effect without a relaunch, through the same controller the app uses,
/// against a sandbox board. Hotkeys use probe keys (F18 and F19) so no key the user types is taken,
/// and starting at login is played by a stand-in: the check never touches the real login items.
@MainActor
struct SettingsCheck {
    @MainActor
    final class FakeLogin: LoginItem {
        var on = false
        func set(_ on: Bool) throws -> String {
            self.on = on
            return on ? "Starts at login (login item)." : "Does not start at login."
        }
    }

    func run(into report: inout CheckReport) async throws {
        let sandbox = try await Task.detached { try Sandbox.start() }.value
        defer { sandbox.stop() }
        let defaults = UserDefaults.scratch()
        // A badge choice saved by an earlier version, now retired.
        defaults.set("needsYou", forKey: "badgeCount")
        let login = FakeLogin()
        let controller = SettingsController(defaults: defaults, login: login)
        let retired = defaults.object(forKey: "badgeCount") == nil
        let client = BoardClient(endpoint: BoardEndpoint(baseURL: URL(string: "http://127.0.0.1:9")!, tokenFile: sandbox.tokenFile))
        let store = BoardStore()
        var posted: [String] = []
        var sounds: [UNNotificationSound?] = []
        let library = ChimeLibrary(folder: sandbox.root.appending(path: "Sounds"))
        let notifier = Notifier(deliver: { posted.append($0.identifier); sounds.append($0.content.sound) }, chimeName: library.name(for:))
        controller.changeSound = { notifier.sound = $0 }
        let attention = Attention(store: store, notifier: notifier,
                                  file: StateFile(url: sandbox.root.appending(path: "settings-attention.json")))
        var badges: [Int] = []
        attention.onCount = { badges.append($0) }
        attention.allowed = { controller.current.notices.contains($0) }
        let feed = BoardFeed(client: client, fleetRoot: sandbox.root)
        controller.moveBoard = { url in
            client.move(to: url)
            Task { await feed.refresh() }
        }
        let hotkey = GlobalHotkey()
        var pressed = 0
        controller.registerHotkey = { key in
            hotkey.unregister()
            return hotkey.register(key) { pressed += 1 }
        }
        defer { hotkey.unregister() }
        let model = SettingsModel(settings: controller.current) { controller.apply(old: $0, new: $1) }

        // Board address: the app starts on a dead address, then Settings moves it to the sandbox.
        store.start(feed: feed)
        defer { store.stop() }
        model.boardText = "ftp://nowhere"
        model.commitBoard()
        let refused = model.feedback.boardFailed
        model.boardText = sandbox.url.absoluteString + "/"
        model.commitBoard()
        try await waitUntil("the board at the new address") { store.board != nil }
        report.expect(refused && client.endpoint.baseURL == sandbox.url && defaults.string(forKey: AppSettings.Key.boardAddress) == sandbox.url.absoluteString,
                      "the board address takes effect at once", "a bad address was refused, then \(sandbox.url.absoluteString) answered with \(store.board?.cards.count ?? 0) cards")

        // Notifications: with new cards turned off, a new card posts nothing. Back on, the next one does.
        model.noticeBinding(.newCard).wrappedValue = false
        _ = try sandbox.dropCard(id: "settings-quiet", title: "Arrives while new cards are off")
        await feed.refresh()
        try await waitUntil("the quiet card") { store.board?.cards.contains { $0.id == "settings-quiet" } == true }
        let quiet = posted.filter { $0.contains("settings-quiet") }.isEmpty
        model.noticeBinding(.newCard).wrappedValue = true
        model.change { $0.sound = .coin }
        _ = try sandbox.dropCard(id: "settings-loud", title: "Arrives while new cards are on")
        await feed.refresh()
        try await waitUntil("a notice for the loud card") { posted.contains { $0.contains("settings-loud") } }
        report.expect(quiet && defaults.stringArray(forKey: AppSettings.Key.notices) == [], "notification kinds take effect at once",
                      "no notice for a new card while New cards was off, one as soon as it was back on")

        // Sound: the notice just posted names the picked chime as copied into the sounds folder, with
        // the app's bytes and a name of its own (the system never finds a sound by its name in the app).
        let installed = library.name(for: .coin) ?? ""
        let copied = sandbox.root.appending(path: "Sounds/\(installed)")
        let sameBytes = (try? Data(contentsOf: copied)) == ChimePlayer.url(.coin).flatMap { try? Data(contentsOf: $0) }
        let coin = UNNotificationSound(named: UNNotificationSoundName(installed))
        let chimes = NoticeSound.allCases.compactMap { sound in
            ChimePlayer.url(sound).flatMap { NSSound(contentsOf: $0, byReference: true) }.map { (sound, $0.duration) }
        }
        let shipped = chimes.count == 3 && chimes.allSatisfy { $0.1 > 0 && $0.1 < 1 }
        report.expect(sounds.last??.isEqual(coin) == true && installed.hasPrefix("chloe-coin-") && sameBytes && shipped
                      && library.name(for: .system) == nil && defaults.string(forKey: AppSettings.Key.sound) == "coin",
                      "the notification sound takes effect at once",
                      "the next notice after picking Coin plays \(installed), copied to the sounds folder. In the app: "
                      + chimes.map { "\($0.0.rawValue) \(String(format: "%.2f", $0.1)) s" }.joined(separator: ", "))

        // Badge: there is no choice any more. A saved "Cards that need you" is dropped at
        // launch, and the badge counts what the bell lists.
        attention.recount()
        let bell = attention.needsYou().count, open = store.board?.cards.filter(BoardEvents.isOpen).count ?? -1
        report.expect(retired && badges.last == bell && defaults.object(forKey: "badgeCount") == nil,
                      "a saved badge choice is retired and the badge counts what the bell lists",
                      "saved \"needsYou\" removed at launch: \(retired); badge \(badges.last ?? -1), bell \(bell) (open cards \(open))")

        // Launch at login goes to the login item at once (a stand-in here).
        model.change { $0.launchAtLogin = true }
        report.expect(login.on && model.feedback.login == "Starts at login (login item)." && defaults.bool(forKey: AppSettings.Key.launchAtLogin),
                      "starting at login takes effect at once", model.feedback.login ?? "")

        // Hotkey: a new key works at once, a clash with another holder is reported and the old
        // key stays, and a key Fleet's menus use is refused before it is tried.
        let f19 = Hotkey(key: "f19", modifiers: [.control, .option, .shift])
        let f18 = Hotkey(key: "f18", modifiers: [.control, .option, .shift])
        model.change { $0.quickCommand = f19 }
        let tookF19 = !model.feedback.hotkeyFailed && defaults.string(forKey: AppSettings.Key.quickCommand) == f19.text
        report.expect(tookF19, "a new hotkey takes effect at once", model.feedback.hotkey ?? "")
        // A clash: a key macOS has on (read from the system's own list here, as the app reads it),
        // or the stand-in system list when this Mac has none on.
        let system = GlobalHotkey.systemShortcuts().first { s in Hotkey.key(forCode: s.code) != nil && s.modifiers != 0 }
        let taken = system.flatMap { s in Hotkey(keyCode: s.code, modifiers: Self.modifiers(s.modifiers)) } ?? f18
        if system == nil { controller.systemClash = { $0 == f18 ? "stand-in clash" : nil } }
        model.change { $0.quickCommand = taken }
        let clash = model.feedback.hotkeyFailed && model.settings.quickCommand == f19 && controller.current.quickCommand == f19
            && defaults.string(forKey: AppSettings.Key.quickCommand) == f19.text
        let clashText = model.feedback.hotkey ?? ""
        model.record(Hotkey(key: "k", modifiers: .command))
        let menuClash = model.feedback.hotkey ?? ""
        report.expect(clash && menuClash.contains("Search"), "a hotkey clash is detected and reported",
                      "\(clashText) / \(menuClash)")
    }

    static func modifiers(_ carbon: UInt32) -> Hotkey.Modifiers {
        var m: Hotkey.Modifiers = []
        if carbon & UInt32(controlKey) != 0 { m.insert(.control) }
        if carbon & UInt32(optionKey) != 0 { m.insert(.option) }
        if carbon & UInt32(shiftKey) != 0 { m.insert(.shift) }
        if carbon & UInt32(cmdKey) != 0 { m.insert(.command) }
        return m
    }
}
