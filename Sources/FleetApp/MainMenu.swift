import AppKit
import FleetModel

/// The menu bar menus. Edit commands matter most: without them, copy and paste do not reach
/// the text boxes.
@MainActor
enum MainMenu {
    /// `commands` gets every board command from FleetModel's shortcut list as `performShortcut:`
    /// with the command's index in `Shortcuts.all` as the item's tag.
    static func make(openBoard: Selector, commands: AnyObject, openSettings: Selector? = nil) -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu("Chloe", [
            item("About Chloe", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
        ] + (openSettings.map { [item("Settings\u{2026}", $0, ","), .separator()] } ?? []) + [
            item("Hide Chloe", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit Chloe", #selector(NSApplication.terminate(_:)), "q"),
        ]))
        main.addItem(submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ]))
        for name in Shortcuts.menus {
            let menu = submenu(name, Shortcuts.all.enumerated().filter { $0.element.menu == name && !$0.element.alternate }.map { i, s in
                shortcutItem(s, tag: i, target: commands)
            })
            // Plain keys stay with the window, which routes them unless a text field is being typed in.
            menu.submenu = PlainKeyMenu(copying: menu.submenu!)
            main.addItem(menu)
        }
        let window = submenu("Window", [
            item("Board", openBoard, "0"),
            .separator(),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        NSApp.windowsMenu = window.submenu
        main.insertItem(window, at: main.items.count - 1)
        NSApp.helpMenu = main.items.last?.submenu
        return main
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        return holder
    }

    /// What Shift makes of a punctuation key on a US keyboard.
    static let shiftedMarks: [String: String] = [".": ">", ",": "<", "/": "?", ";": ":", "[": "{", "]": "}", "-": "_", "=": "+"]

    private static func shortcutItem(_ s: Shortcut, tag: Int, target: AnyObject) -> NSMenuItem {
        let key: String = switch s.key {
        // AppKit's own form for a Shift shortcut is the upper case letter, or the shifted mark
        // for punctuation (Shift+Cmd+. is Cmd+>, as Help's Cmd+? is Shift+Cmd+/).
        case .character(let c): s.modifiers.contains(.shift) ? (Self.shiftedMarks[c] ?? c.uppercased()) : c
        case .up: String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case .down: String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case .return: "\r"
        case .escape: "\u{1b}"
        case .tab: "\t"
        }
        var mask: NSEvent.ModifierFlags = []
        if s.modifiers.contains(.command) { mask.insert(.command) }
        if s.modifiers.contains(.option) { mask.insert(.option) }
        // A shifted mark already carries Shift in its character.
        var shiftInKey = false
        if case .character(let c) = s.key { shiftInKey = Self.shiftedMarks[c] != nil }
        if s.modifiers.contains(.shift), !shiftInKey { mask.insert(.shift) }
        if s.modifiers.contains(.control) { mask.insert(.control) }
        let item = NSMenuItem(title: s.title, action: Selector(("performShortcut:")), keyEquivalent: key)
        item.keyEquivalentModifierMask = mask
        item.tag = tag
        item.target = target
        return item
    }

    private static func item(_ title: String, _ action: Selector, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}

/// A menu that shows plain keys (arrows, Return, Esc, Tab) next to its items but leaves those
/// key presses to the window, so a menu never takes a key from a text field.
final class PlainKeyMenu: NSMenu {
    convenience init(copying menu: NSMenu) {
        self.init(title: menu.title)
        for item in menu.items {
            menu.removeItem(item)
            addItem(item)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        // Cmd+Up and Cmd+Down in a text box move its cursor, not the board.
        let key = Self.arrow(event.keyCode), modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let number = event.windowNumber
        let keepsInText = MainActor.assumeIsolated {
            guard let key, let window = (NSApp.window(withWindowNumber: number) ?? NSApp.keyWindow) as? KeyRoutingWindow,
                  window.isTyping else { return false }
            return Shortcuts.keepsInText(key, modifiers: modifiers == .command ? .command : [])
        }
        if keepsInText { return false }
        return super.performKeyEquivalent(with: event)
    }

    private static func arrow(_ keyCode: UInt16) -> Key? {
        keyCode == 126 ? .up : keyCode == 125 ? .down : nil
    }
}
