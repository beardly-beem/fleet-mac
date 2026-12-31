import AppKit
import FleetModel
import FleetUI

/// No key plays the macOS error sound. Each place the user can be (the list, the detail, Tell
/// the agent, a text box, the chat, search, the help sheet) gets the keys he might press there,
/// and every key that would play the sound is a fail with its name. A shortcut whose menu
/// item is switched off also plays it, so those count too. Copy with nothing selected and Undo
/// with nothing to undo sound as in every Mac app, and are left out.
@MainActor
struct BeepCheck {
    /// One key as the keyboard sends it.
    struct Press {
        let name: String
        let code: UInt16
        let chars: String
        var flags: NSEvent.ModifierFlags = []
    }

    static let keys: [Press] = [
        Press(name: "x", code: 7, chars: "x"),
        Press(name: "Space", code: 49, chars: " "),
        Press(name: "Return", code: 36, chars: "\r"),
        Press(name: "Esc", code: 53, chars: "\u{1b}"),
        Press(name: "Left", code: 123, chars: String(UnicodeScalar(NSLeftArrowFunctionKey)!), flags: [.function, .numericPad]),
        Press(name: "Right", code: 124, chars: String(UnicodeScalar(NSRightArrowFunctionKey)!), flags: [.function, .numericPad]),
        Press(name: "Up", code: 126, chars: String(UnicodeScalar(NSUpArrowFunctionKey)!), flags: [.function, .numericPad]),
        Press(name: "Down", code: 125, chars: String(UnicodeScalar(NSDownArrowFunctionKey)!), flags: [.function, .numericPad]),
        Press(name: "Delete", code: 51, chars: "\u{7f}"),
        Press(name: "Tab", code: 48, chars: "\t"),
        Press(name: "Shift+Tab", code: 48, chars: "\u{19}", flags: .shift),
        Press(name: "Page Down", code: 121, chars: String(UnicodeScalar(NSPageDownFunctionKey)!), flags: .function),
        Press(name: "Home", code: 115, chars: String(UnicodeScalar(NSHomeFunctionKey)!), flags: .function),
        Press(name: "Cmd+[", code: 33, chars: "[", flags: .command),
        Press(name: "Cmd+]", code: 30, chars: "]", flags: .command),
    ]

    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        let native = rig.native
        let window = native.window
        guard let routing = window as? KeyRoutingWindow else { return }
        let menu = MainMenu.make(openBoard: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), commands: native)
        var unhandled = 0
        routing.onUnhandledKey = { _ in unhandled += 1 }

        /// Sends one key the way AppKit does (the menus see a key with Command first) and says
        /// whether it would have played the sound.
        func beeps(_ p: Press) -> String? {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: p.flags, timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, characters: p.chars,
                                               charactersIgnoringModifiers: p.chars, isARepeat: false, keyCode: p.code) else { return nil }
            let before = unhandled
            if p.flags.contains(.command) {
                if let item = Self.item(in: menu, for: event) {
                    menu.update()
                    let on = (item.target as? NSObject).map { target in
                        (target as? NSMenuItemValidation)?.validateMenuItem(item) ?? true
                    } ?? (NSApp.target(forAction: item.action!, to: nil, from: item) != nil || window.firstResponder?.responds(to: item.action!) == true)
                    if !on { return "\(p.name) (its menu item \(item.title) is off)" }
                }
                if menu.performKeyEquivalent(with: event) { return nil }
            }
            window.sendEvent(event)
            rig.render()
            return unhandled > before ? p.name : nil
        }

        /// Puts the board in one place, presses every key there and puts it back each time.
        func place(_ name: String, keys: [Press] = Self.keys, _ setUp: () async throws -> Void) async throws {
            var found: [String] = []
            for p in keys {
                try await setUp()
                rig.render()
                if let beep = beeps(p) { found.append(beep) }
            }
            report.expect(found.isEmpty, "no error sound in \(name)", found.isEmpty ? "\(keys.count) keys" : "sound on \(found.joined(separator: ", "))")
        }

        func reset(_ view: BoardView = .quest) {
            window.makeFirstResponder(nil)
            if model.search != nil { model.closeSearch() }
            if model.showingHelp { model.perform(.showHelp) }
            if model.view != view { model.show(view) }
            if model.focus != .list { model.perform(.focusList) }
        }

        try await place("the list") { reset() }
        try await place("the detail") { reset(); model.perform(.focusDetail) }
        try await place("Tell \(AgentName.midSentence)") {
            reset()
            model.showInspector = true
            while model.focus != .inspector { model.perform(.nextPane) }
        }
        try await place("the Tell \(AgentName.midSentence) box") {
            reset()
            if let cardID = model.selection?.cardID { model.focusComposer(.card(cardID)) }
            try await waitUntil("the Tell \(AgentName.midSentence) box has the cursor", timeout: .seconds(3)) {
                rig.render(); return window.firstResponder is MessageTextView
            }
        }
        try await place("the chat list") { reset(.chat) }
        try await place("the chat box") {
            reset(.chat)
            model.focusComposer(.chat)
            try await waitUntil("the chat box has the cursor", timeout: .seconds(3)) {
                rig.render(); return window.firstResponder is MessageTextView
            }
        }
        try await place("Projects") { reset(.projects) }
        try await place("search") { reset(); model.openSearch(); rig.render() }
        try await place("the shortcut list") { reset(); model.perform(.showHelp); rig.render() }
        reset()
    }

    /// The menu item a key event would pick, if any.
    static func item(in menu: NSMenu, for event: NSEvent) -> NSMenuItem? {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        for item in menu.items {
            if let sub = item.submenu, let found = Self.item(in: sub, for: event) { return found }
            if !item.keyEquivalent.isEmpty, item.keyEquivalent.lowercased() == key,
               item.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift]) == mods { return item }
        }
        return nil
    }
}
