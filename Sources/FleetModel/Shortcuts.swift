/// Every board command and its keys, in one place. The app builds its menus from this list and
/// routes key presses through it, so a menu and its key can never disagree.
public enum BoardCommand: Hashable, Sendable {
    case show(BoardView)
    /// The next or previous item inside the detail (a project's items, or a step of scrolling).
    /// In the list it moves the selection, as the card keys do.
    case nextItem, previousItem
    /// The next or previous card from anywhere, even while reading the detail.
    case nextCard, previousCard
    case focusDetail, focusList
    case nextPane, previousPane
    case openInBrowser
    // Card actions. Sends and outward choices then ask for Touch ID, which is their confirm.
    case send, sendAll, save, copyDraft
    /// Choice 1 to 4 on the card.
    case choose(Int)
    case done, dismiss, reopen
    /// Opens the snooze picker, where 1 to 5 pick a time.
    case snooze
    /// Preset 1 to 4, or 5 for Pick a time, while the snooze picker is open.
    case snoozePick(Int)
    /// Opens the Tell panel with the keyboard in its box, or closes it when it already has the keyboard.
    case replyToChloe, attachFiles
    case openSource, openProject
    case openChat
    /// Opens or closes the search palette.
    case search
    /// Back and Forward through the places the user visited, as in Safari or Finder.
    case back, forward
    /// Folds the sidebar to its rail of icons, or unfolds it.
    case toggleSidebar
    /// Stops the agent's chat turn, or cancels a Tell panel note the agent does not have yet.
    case stop
    /// Opens or closes the sheet of every shortcut.
    case showHelp
    /// Bigger or smaller text, or back to the default size.
    case textBigger, textSmaller, textDefault
}

/// A key on the keyboard, as the shortcut list names it.
public enum Key: Hashable, Sendable {
    case character(String)
    case up, down, `return`, escape, tab
}

public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = KeyModifiers(rawValue: 1)
    public static let option = KeyModifiers(rawValue: 2)
    public static let shift = KeyModifiers(rawValue: 4)
    public static let control = KeyModifiers(rawValue: 8)
}

public struct Shortcut: Hashable, Sendable {
    /// The key as the menus draw it: "⌥⌘1", "⇧⌘↩", "Esc".
    public var keyText: String { Shortcuts.keyText(key, modifiers) }

    public var command: BoardCommand
    public var title: String
    /// The menu it is listed in.
    public var menu: String
    public var key: Key
    public var modifiers: KeyModifiers
    /// A second key for a command the menus list once (Ctrl+K beside Cmd+K).
    public var alternate = false
}

public enum Shortcuts {
    /// One entry per command, with the key its menu item shows. Number keys without Cmd also
    /// switch views (see `command(for:modifiers:typing:)`), as on the web board.
    public static let all: [Shortcut] = {
        var list = BoardView.allCases.map {
            Shortcut(command: .show($0), title: $0.title, menu: "View", key: .character(String($0.key)), modifiers: .command)
        }
        list += [
            Shortcut(command: .previousCard, title: "Previous Card", menu: "Go", key: .up, modifiers: []),
            Shortcut(command: .nextCard, title: "Next Card", menu: "Go", key: .down, modifiers: []),
            Shortcut(command: .previousItem, title: "Previous Item", menu: "Go", key: .up, modifiers: .command),
            Shortcut(command: .nextItem, title: "Next Item", menu: "Go", key: .down, modifiers: .command),
            Shortcut(command: .focusDetail, title: "Read Detail", menu: "Go", key: .return, modifiers: []),
            Shortcut(command: .focusList, title: "Leave Text Box or Back to List", menu: "Go", key: .escape, modifiers: []),
            Shortcut(command: .nextPane, title: "Next Pane", menu: "Go", key: .tab, modifiers: []),
            Shortcut(command: .previousPane, title: "Previous Pane", menu: "Go", key: .tab, modifiers: .shift),
            Shortcut(command: .openChat, title: "Open Chat", menu: "Go", key: .character("."), modifiers: .command),
            Shortcut(command: .search, title: "Search\u{2026}", menu: "Go", key: .character("k"), modifiers: .command),
            Shortcut(command: .search, title: "Search\u{2026}", menu: "Go", key: .character("k"), modifiers: .control, alternate: true),
            Shortcut(command: .back, title: "Back", menu: "Go", key: .character("["), modifiers: .command),
            Shortcut(command: .forward, title: "Forward", menu: "Go", key: .character("]"), modifiers: .command),
            Shortcut(command: .send, title: "Send", menu: "Card", key: .return, modifiers: .command),
            Shortcut(command: .sendAll, title: "Send All", menu: "Card", key: .return, modifiers: [.command, .shift]),
            Shortcut(command: .save, title: "Save Edits", menu: "Card", key: .character("s"), modifiers: .command),
            Shortcut(command: .copyDraft, title: "Copy Draft", menu: "Card", key: .character("c"), modifiers: [.command, .shift]),
        ]
        list += (1...4).map {
            Shortcut(command: .choose($0), title: "Choice \($0)", menu: "Card", key: .character(String($0)), modifiers: [.command, .option])
        }
        list += [
            Shortcut(command: .done, title: "Done", menu: "Card", key: .character("d"), modifiers: .command),
            Shortcut(command: .dismiss, title: "Dismiss", menu: "Card", key: .character("d"), modifiers: [.command, .shift]),
            Shortcut(command: .snooze, title: "Snooze\u{2026}", menu: "Card", key: .character("s"), modifiers: [.command, .option]),
            Shortcut(command: .reopen, title: "Reopen", menu: "Card", key: .character("r"), modifiers: [.command, .shift]),
            Shortcut(command: .replyToChloe, title: "Tell \(AgentName.midSentence)", menu: "Card", key: .character("r"), modifiers: .command),
            Shortcut(command: .attachFiles, title: "Attach Files\u{2026}", menu: "Card", key: .character("a"), modifiers: [.command, .shift]),
            Shortcut(command: .stop, title: "Stop \(AgentName.midSentence)", menu: "Card", key: .character("."), modifiers: [.command, .shift]),
            Shortcut(command: .openSource, title: "Open Source", menu: "Card", key: .character("o"), modifiers: .command),
            Shortcut(command: .openProject, title: "Open Project", menu: "Card", key: .character("o"), modifiers: [.command, .shift]),
            Shortcut(command: .openInBrowser, title: "Open Board in Browser", menu: "Card", key: .character("e"), modifiers: .command),
            Shortcut(command: .toggleSidebar, title: "Fold or Unfold Sidebar", menu: "View", key: .character("s"), modifiers: [.command, .control]),
            Shortcut(command: .textBigger, title: "Bigger Text", menu: "View", key: .character("="), modifiers: .command),
            Shortcut(command: .textSmaller, title: "Smaller Text", menu: "View", key: .character("-"), modifiers: .command),
            Shortcut(command: .textDefault, title: "Default Text Size", menu: "View", key: .character("0"), modifiers: .command),
            Shortcut(command: .showHelp, title: "Keyboard Shortcuts", menu: "Help", key: .character("/"), modifiers: .command),
        ]
        return list
    }()

    /// The snooze picker's keys: 1 to 4 for the presets, 5 for Pick a time.
    public static let snoozePicks: [Shortcut] = (Snooze.presets(now: .now).map(\.title) + [Snooze.pickTitle]).enumerated().map { i, title in
        Shortcut(command: .snoozePick(i + 1), title: title, menu: "Snooze", key: .character(String(i + 1)), modifiers: [])
    }

    /// The command a key press means, or nil to leave the key alone. While the user types in a
    /// text field, keys without Cmd, Option or Control belong to the field.
    /// While the snooze picker is open, 1 to 5 pick a time and Esc closes it. Esc in a text
    /// box leaves the box, so the plain keys work again.
    public static func command(for key: Key, modifiers: KeyModifiers, typing: Bool, snoozePicking: Bool = false) -> BoardCommand? {
        let plain = modifiers.isDisjoint(with: [.command, .option, .control])
        if snoozePicking && plain && !modifiers.contains(.shift) {
            if key == .escape { return .snooze }
            if let pick = snoozePicks.first(where: { $0.key == key }) { return pick.command }
        }
        if typing && plain { return key == .escape && !modifiers.contains(.shift) ? .focusList : nil }
        if typing && keepsInText(key, modifiers: modifiers) { return nil }
        if plain, !modifiers.contains(.shift), case .character(let c) = key, let n = Int(c), let view = BoardView(key: n) {
            return .show(view)
        }
        return all.first { $0.key == key && $0.modifiers == modifiers }?.command
    }

    /// A key as the menus draw it: "⌥⌘1", "⇧⌘↩", "Esc".
    public static func keyText(_ key: Key, _ modifiers: KeyModifiers) -> String {
        var text = ""
        if modifiers.contains(.control) { text += "\u{2303}" }
        if modifiers.contains(.option) { text += "\u{2325}" }
        if modifiers.contains(.shift) { text += "\u{21E7}" }
        if modifiers.contains(.command) { text += "\u{2318}" }
        switch key {
        case .character(let c): text += c.uppercased()
        case .up: text += "\u{2191}"
        case .down: text += "\u{2193}"
        case .return: text += "\u{21A9}"
        case .escape: text += "Esc"
        case .tab: text += "\u{21E5}"
        }
        return text
    }

    /// The menus the board's commands live in, in menu bar order.
    public static let menus = ["View", "Go", "Card", "Help"]

    /// The help sheet: every command the menus show, by menu, each with its second key if it has one.
    public static func help() -> [(menu: String, items: [(shortcut: Shortcut, also: Shortcut?)])] {
        menus.map { menu in
            (menu, all.filter { $0.menu == menu && !$0.alternate }.map { s in
                (s, all.first { $0.alternate && $0.command == s.command })
            })
        }
    }

    /// Keys macOS keeps for itself, or that every Mac app gives the same meaning. A board
    /// command must not take one.
    public static let reserved: [(Key, KeyModifiers)] = [
        (.character("q"), .command), (.character("w"), .command), (.character("h"), .command), (.character("m"), .command),
        (.character("h"), [.command, .option]), (.character("m"), [.command, .option]), (.character("d"), [.command, .option]),
        (.character(","), .command), (.character("`"), .command), (.tab, .command), (.character(" "), .command), (.character(" "), .control),
        (.character("q"), [.command, .control]), (.character("f"), [.command, .control]), (.escape, [.command, .option]),
        (.character("3"), [.command, .shift]), (.character("4"), [.command, .shift]), (.character("5"), [.command, .shift]),
        (.character("/"), [.command, .shift]),
        (.character("c"), .command), (.character("v"), .command), (.character("x"), .command), (.character("a"), .command),
        (.character("z"), .command), (.character("z"), [.command, .shift]),
    ]

    /// Two commands on one key, or a command on a reserved key. Empty when the list is sound.
    public static func problems() -> [String] {
        var out: [String] = []
        for (i, a) in all.enumerated() {
            for b in all.dropFirst(i + 1) where a.key == b.key && a.modifiers == b.modifiers && a.command != b.command {
                out.append("\(a.title) and \(b.title) share \(a.keyText)")
            }
            if reserved.contains(where: { $0.0 == a.key && $0.1 == a.modifiers }) { out.append("\(a.title) takes the reserved \(a.keyText)") }
        }
        return out
    }

    /// Keys a text box keeps for itself even though a menu item shows them: Cmd+Up and Cmd+Down
    /// jump to the start or end of the text.
    public static func keepsInText(_ key: Key, modifiers: KeyModifiers) -> Bool {
        (key == .up || key == .down) && modifiers == .command
    }

    /// Whether a menu item answers this key, so the window leaves it to the menus.
    public static func inMenu(_ key: Key, modifiers: KeyModifiers) -> Bool {
        all.contains { $0.key == key && $0.modifiers == modifiers && !$0.alternate }
    }

}
