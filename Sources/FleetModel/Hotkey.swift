/// A global key combination, written the way it is stored in the app's settings:
/// modifiers and a key joined by "+", for example "control+option+c".
public struct Hotkey: Equatable, Sendable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    /// The key's name in `keyCodes`, such as "c" or "space".
    public var key: String
    public var modifiers: Modifiers

    /// Control+Option+C. The user's pick: Control+Option+Space is taken by another app's quick entry.
    public static let quickCommandDefault = Hotkey(key: "c", modifiers: [.control, .option])

    public init(key: String, modifiers: Modifiers) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Nil for an unknown key or modifier, or for a key with no modifier (it would block typing).
    public init?(_ text: String) {
        var modifiers: Modifiers = []
        var key: String?
        for part in text.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "control", "ctrl": modifiers.insert(.control)
            case "option", "alt": modifiers.insert(.option)
            case "shift": modifiers.insert(.shift)
            case "command", "cmd": modifiers.insert(.command)
            default:
                guard key == nil, Self.keyCodes[part] != nil else { return nil }
                key = part
            }
        }
        guard let key, !modifiers.isEmpty else { return nil }
        self.init(key: key, modifiers: modifiers)
    }

    /// The form the settings store.
    public var text: String {
        names.map { $0.lowercased() }.joined(separator: "+") + "+" + key
    }

    /// How menus and notes show it, for example "Control+Option+C".
    public var display: String {
        (names + [key.count == 1 ? key.uppercased() : key.capitalized]).joined(separator: "+")
    }

    /// The macOS virtual key code (the Carbon kVK values).
    public var keyCode: UInt32 { Self.keyCodes[key] ?? 0 }

    private var names: [String] {
        [(Modifiers.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command")]
            .filter { modifiers.contains($0.0) }.map(\.1)
    }

    static let keyCodes: [String: UInt32] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
        "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
        "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "9": 0x19,
        "7": 0x1A, "8": 0x1C, "0": 0x1D, "o": 0x1F, "u": 0x20, "i": 0x22, "p": 0x23, "l": 0x25,
        "j": 0x26, "k": 0x28, "n": 0x2D, "m": 0x2E, "space": 0x31, "return": 0x24, "escape": 0x35,
        "f13": 0x69, "f14": 0x6B, "f15": 0x71, "f16": 0x6A, "f17": 0x40, "f18": 0x4F, "f19": 0x50,
    ]
}
