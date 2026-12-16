import Testing
@testable import FleetModel

struct HotkeyTests {
    @Test func theDefaultIsControlOptionC() {
        let key = Hotkey.quickCommandDefault
        #expect(key.display == "Control+Option+C")
        #expect(key.text == "control+option+c")
        #expect(key.keyCode == 0x08)
        #expect(Hotkey(key.text) == key)
    }

    @Test func readsTheStoredForm() {
        #expect(Hotkey("Ctrl + Cmd + Space") == Hotkey(key: "space", modifiers: [.control, .command]))
        #expect(Hotkey("option+shift+k")?.display == "Option+Shift+K")
    }

    @Test(arguments: ["c", "control+option", "control+option+c+d", "hyper+c", "control+ä", ""])
    func refusesWhatCannotBeAHotkey(_ text: String) {
        #expect(Hotkey(text) == nil)
    }
}
