import Foundation

/// The kinds of notification the user can turn on or off.
public enum NoticeKind: String, CaseIterable, Codable, Sendable {
    case newCard, chloeChat, cardReply, sendFailed, watcherStale, meetingPrep

    public init(_ event: BoardEvent) {
        switch event {
        case .newCard: self = .newCard
        case .chloeChat: self = .chloeChat
        case .cardReply: self = .cardReply
        case .sendFailed: self = .sendFailed
        case .watcherStale: self = .watcherStale
        }
    }

    public var title: String {
        switch self {
        case .newCard: "New cards"
        case .chloeChat: "\(AgentName.current)'s chat replies"
        case .cardReply: "\(AgentName.current)'s replies on a card"
        case .sendFailed: "Failed sends"
        case .watcherStale: "A stale watcher"
        case .meetingPrep: "Meeting prep, 15 minutes before"
        }
    }
}

/// The sound a notification plays: one of Fleet's three chimes (square-wave arpeggios made
/// by scripts/make-chimes.py and shipped in the app), or the Mac's own.
public enum NoticeSound: String, CaseIterable, Codable, Sendable {
    case rise, coin, level, system

    public var title: String {
        switch self {
        case .rise: "Rise (three notes up)"
        case .coin: "Coin (two notes)"
        case .level: "Level up (three high notes)"
        case .system: "macOS default"
        }
    }

    /// The file in the app's resources. Nil for the Mac's own sound.
    public var fileName: String? {
        self == .system ? nil : "chloe-\(rawValue).caf"
    }

    /// The chime's name among the Mac's sounds, from a hash of its content, so a changed chime
    /// never reuses a name the system has already looked up. Nil for the Mac's own sound.
    public func installedName(digest: String) -> String? {
        self == .system ? nil : "chloe-\(rawValue)-\(digest).caf"
    }
}

/// The app's settings, as the Settings window shows them and the app's defaults store them.
public struct AppSettings: Equatable, Sendable {
    public var quickCommand: Hotkey
    public var notices: Set<NoticeKind>
    public var sound: NoticeSound
    /// A step of `TextSize`: 0 is the default.
    public var textSize: Int
    public var launchAtLogin: Bool
    public var boardAddress: URL

    public static let defaultBoard = URL(string: "http://127.0.0.1:4317")!

    /// The keys in the app's defaults. The hotkey keeps the key it had before the window.
    public enum Key {
        public static let quickCommand = "quickCommandHotkey"
        public static let notices = "noticeKindsOff"
        public static let sound = "noticeSound"
        public static let textSize = "textSize"
        public static let launchAtLogin = "launchAtLogin"
        public static let boardAddress = "boardAddress"
        /// Keys earlier versions stored and this one drops. "badgeCount" chose what the badge
        /// counted; it always counts what the bell lists now.
        public static let retired = ["badgeCount"]
    }

    public init(quickCommand: Hotkey = .quickCommandDefault, notices: Set<NoticeKind> = Set(NoticeKind.allCases),
                sound: NoticeSound = .rise, textSize: Int = 0, launchAtLogin: Bool = false, boardAddress: URL = defaultBoard) {
        self.quickCommand = quickCommand
        self.notices = notices
        self.sound = sound
        self.textSize = TextSize.clamp(textSize)
        self.launchAtLogin = launchAtLogin
        self.boardAddress = boardAddress
    }

    /// Reads stored values. A missing or unreadable value keeps its default. Notices are stored
    /// as the kinds turned off, so a kind added later starts on.
    public init(read: (String) -> Any?) {
        self.init()
        if let text = read(Key.quickCommand) as? String, let key = Hotkey(text) { quickCommand = key }
        if let off = read(Key.notices) as? [String] { notices = Set(NoticeKind.allCases).subtracting(off.compactMap(NoticeKind.init)) }
        if let raw = read(Key.sound) as? String, let sound = NoticeSound(rawValue: raw) { self.sound = sound }
        if let step = read(Key.textSize) as? Int { textSize = TextSize.clamp(step) }
        if let on = read(Key.launchAtLogin) as? Bool { launchAtLogin = on }
        if let text = read(Key.boardAddress) as? String, let url = Self.boardURL(text) { boardAddress = url }
    }

    /// The values to store.
    public var stored: [String: Any] {
        [
            Key.quickCommand: quickCommand.text,
            Key.notices: NoticeKind.allCases.filter { !notices.contains($0) }.map(\.rawValue),
            Key.sound: sound.rawValue,
            Key.textSize: textSize,
            Key.launchAtLogin: launchAtLogin,
            Key.boardAddress: boardAddress.absoluteString,
        ]
    }

    /// An http or https address with a host, without a trailing slash. Nil for anything else.
    public static func boardURL(_ text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespaces)
        while t.hasSuffix("/") { t.removeLast() }
        guard let url = URL(string: t), ["http", "https"].contains(url.scheme ?? ""), url.host?.isEmpty == false,
              url.query == nil, url.path.isEmpty else { return nil }
        return url
    }
}

public extension Hotkey {
    /// Why a combination cannot be the quick command, or nil when it can: a key macOS keeps
    /// for itself, or one the board's own menus use. A clash with another app shows only when
    /// the system refuses to register it.
    var clash: String? {
        let reserved: [Hotkey] = [
            Hotkey(key: "space", modifiers: .command), Hotkey(key: "space", modifiers: .control),
            Hotkey(key: "space", modifiers: [.command, .option]), Hotkey(key: "q", modifiers: .command),
            Hotkey(key: "q", modifiers: [.command, .control]), Hotkey(key: "h", modifiers: .command),
            Hotkey(key: "m", modifiers: .command), Hotkey(key: "w", modifiers: .command),
            Hotkey(key: "3", modifiers: [.command, .shift]), Hotkey(key: "4", modifiers: [.command, .shift]),
            Hotkey(key: "5", modifiers: [.command, .shift]),
        ]
        if reserved.contains(self) { return "\(display) belongs to macOS." }
        if let s = Shortcuts.all.first(where: { $0.key == .character(key) && $0.modifiers == keyModifiers }) {
            return "\(display) is \(s.title) in Fleet's own menus."
        }
        if let s = Shortcuts.reserved.first(where: { $0.0 == .character(key) && $0.1 == keyModifiers }) {
            return "\(display) is a standard Mac shortcut (\(Shortcuts.keyText(s.0, s.1)))."
        }
        return nil
    }

    private var keyModifiers: KeyModifiers {
        var m: KeyModifiers = []
        if modifiers.contains(.command) { m.insert(.command) }
        if modifiers.contains(.option) { m.insert(.option) }
        if modifiers.contains(.shift) { m.insert(.shift) }
        if modifiers.contains(.control) { m.insert(.control) }
        return m
    }

    /// The key name for a macOS virtual key code, the reverse of `keyCode`.
    static func key(forCode code: UInt32) -> String? {
        keyCodes.first { $0.value == code }?.key
    }

    /// The combination a key press makes, or nil for a key the setting does not take or a
    /// press with no modifier.
    init?(keyCode: UInt32, modifiers: Modifiers) {
        guard let key = Self.key(forCode: keyCode), !modifiers.isEmpty else { return nil }
        self.init(key: key, modifiers: modifiers)
    }
}
