import FleetModel
import Foundation
import Testing

struct AppSettingsTests {
    @Test func storedValuesReadBack() {
        var s = AppSettings()
        s.quickCommand = Hotkey(key: "j", modifiers: [.control, .option])
        s.notices.remove(.cardReply)
        s.sound = .level
        s.textSize = 3
        s.launchAtLogin = true
        s.boardAddress = URL(string: "http://kades-mbp.local:4317")!
        let stored = s.stored
        #expect(AppSettings { stored[$0] } == s)
        #expect(stored[AppSettings.Key.notices] as? [String] == ["cardReply"])
        #expect(stored[AppSettings.Key.quickCommand] as? String == "control+option+j")
    }

    @Test func missingOrBadValuesKeepTheDefaults() {
        let s = AppSettings { [AppSettings.Key.sound: "honk", AppSettings.Key.boardAddress: "ftp://x", AppSettings.Key.quickCommand: "j"][$0] }
        #expect(s == AppSettings())
        // A notice kind added later starts on, because only the ones turned off are stored.
        #expect(AppSettings { $0 == AppSettings.Key.notices ? ["newCard", "gone"] : nil }.notices == Set(NoticeKind.allCases).subtracting([.newCard]))
    }

    @Test func soundsNameTheirChimes() {
        #expect(AppSettings().sound == .rise)
        #expect(NoticeSound.allCases.compactMap(\.fileName) == ["chloe-rise.caf", "chloe-coin.caf", "chloe-level.caf"])
        #expect(NoticeSound.system.fileName == nil)
        #expect(NoticeSound.coin.installedName(digest: "1a2b3c4d") == "chloe-coin-1a2b3c4d.caf")
        #expect(NoticeSound.system.installedName(digest: "1a2b3c4d") == nil)
    }

    @Test func boardAddressesAreCheckedAndTidied() {
        #expect(AppSettings.boardURL(" http://127.0.0.1:4317/ ")?.absoluteString == "http://127.0.0.1:4317")
        #expect(AppSettings.boardURL("https://board.example")?.absoluteString == "https://board.example")
        #expect(AppSettings.boardURL("127.0.0.1:4317") == nil)
        #expect(AppSettings.boardURL("http://127.0.0.1:4317/api/cards") == nil)
    }

    @Test func aHotkeyClashSaysWhy() {
        #expect(Hotkey(key: "space", modifiers: .command).clash == "Command+Space belongs to macOS.")
        #expect(Hotkey(key: "k", modifiers: .command).clash == "Command+K is Search\u{2026} in Chloe's own menus.")
        #expect(Hotkey(key: "c", modifiers: .command).clash == "Command+C is a standard Mac shortcut (\u{2318}C).")
        #expect(Hotkey.quickCommandDefault.clash == nil)
    }

    @Test func aKeyPressBecomesAHotkey() {
        #expect(Hotkey(keyCode: 0x08, modifiers: [.control, .option]) == .quickCommandDefault)
        #expect(Hotkey(keyCode: 0x08, modifiers: []) == nil)
        #expect(Hotkey(keyCode: 0x7F, modifiers: .command) == nil)
    }

    @Test func aSavedBadgeChoiceIsRetired() {
        #expect(AppSettings.Key.retired == ["badgeCount"])
        #expect(AppSettings { $0 == "badgeCount" ? "needsYou" : nil } == AppSettings())
        #expect(AppSettings().stored["badgeCount"] == nil)
    }

    @Test func textSizeStepsStayInRange() {
        #expect(TextSize.points(0) == 15 && TextSize.points(6) == 21 && TextSize.points(99) == 21 && TextSize.points(-99) == 12)
        #expect(AppSettings { $0 == AppSettings.Key.textSize ? 40 : nil }.textSize == TextSize.steps.upperBound)
        #expect(TextSize.label(0) == "15 pt (default)" && TextSize.label(2) == "17 pt")
    }
}
