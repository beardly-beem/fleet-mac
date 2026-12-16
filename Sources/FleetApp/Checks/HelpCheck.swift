import AppKit
import FleetModel
import FleetUI
import Foundation

/// The shortcut sheet against the real menus, and remapped menu shortcuts as System Settings >
/// Keyboard > App Shortcuts stores them (NSUserKeyEquivalents, read at launch).
@MainActor
struct HelpCheck {
    func run(into report: inout CheckReport) async throws {
        // app-check.sh launches this check with two remaps, as App Shortcuts stores them:
        // Done on Ctrl+Cmd+J and Search on Ctrl+Cmd+L.
        let remaps = UserDefaults.standard.dictionary(forKey: "NSUserKeyEquivalents") as? [String: String] ?? [:]

        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        let window = rig.native.window
        let menu = MainMenu.make(openBoard: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), commands: rig.native)
        NSApp.mainMenu = menu
        func press(_ key: Key, _ mods: KeyModifiers = []) {
            guard let event = NativeKeysCheck.event(key, mods, window: window) else { return }
            if menu.performKeyEquivalent(with: event) { return }
            window.sendEvent(event)
        }

        let menuTitles = menu.items.compactMap(\.submenu).filter { Shortcuts.menus.contains($0.title) }
            .map { m in "\(m.title): " + m.items.map(\.title).joined(separator: ", ") }
        let sheetTitles = Shortcuts.help().map { g in "\(g.menu): " + g.items.map(\.shortcut.title).joined(separator: ", ") }
        report.expect(menuTitles == sheetTitles, "every menu command is in the sheet and nothing else",
                      "\(sheetTitles.map { $0.split(separator: ",").count }.reduce(0, +)) commands in \(Shortcuts.menus.joined(separator: ", "))")
        report.expect(Shortcuts.problems().isEmpty, "no duplicate or reserved keys", Shortcuts.problems().joined(separator: "; "))

        press(.character("/"), .command)
        let opened = model.showingHelp
        rig.render()
        press(.escape)
        let escClosed = !model.showingHelp
        press(.character("/"), .command)
        press(.character("/"), .command)
        report.expect(opened && escClosed && !model.showingHelp, "Cmd+/ opens the sheet, Esc and Cmd+/ again close it",
                      "Help menu: \(NSApp.helpMenu?.items.map(\.title).joined(separator: ", ") ?? "none")")

        // The remapped keys run their commands. Search opens, and Done closes the selected card.
        press(.character("1"))
        guard let card = model.currentCard else { throw CheckError.timedOut("a card on the Quest log") }
        press(.character("j"), [.command, .control])
        try await waitUntil("the card done") { model.lists?.card(card.id)?.status == .known(.done) }
        press(.character("l"), [.command, .control])
        let searched = model.search != nil
        model.closeSearch()
        report.expect(searched && remaps.count == 2, "two remapped shortcuts work after a relaunch", "Done on \u{2303}\u{2318}J closed \(card.id), Search\u{2026} on \u{2303}\u{2318}L opened the palette")
    }
}
