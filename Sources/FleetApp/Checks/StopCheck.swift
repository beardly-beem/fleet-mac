import AppKit
import FleetModel
import FleetUI

/// The Stop button, against a sandbox server with the two Stop patches. Its Rex is stubbed:
/// a key for a chief pane is written to the sandbox's state folder and never sent.
@MainActor
struct StopCheck {
    static let patches = ["fleetlib-interrupt-chat.patch", "board-server-stop.patch"]
    static let config: [String: any Sendable] = [
        "chief_window": "chief-chat", "events_window": "chief-events",
        "sandbox_rex_windows": [["label": "chief-chat", "window_id": "w-chat"], ["label": "chief-events", "window_id": "w-events"]],
    ]

    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false, patches: Self.patches, config: Self.config)
        defer { rig.stop() }
        let model = rig.model
        let window = rig.native.window
        let menu = MainMenu.make(openBoard: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), commands: rig.native)
        let keysFile = rig.sandbox.root.appending(path: "state/rex-keys.jsonl")
        func keys() -> [[String]] {
            guard let text = try? String(contentsOf: keysFile, encoding: .utf8) else { return [] }
            return text.split(separator: "\n").compactMap {
                (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["args"] as? [String]
            }
        }
        /// Shift+Cmd+. as the keyboard sends it: the characters are ">".
        func pressStop() {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: ">",
                                           charactersIgnoringModifiers: ">", isARepeat: false, keyCode: 47) else { return }
            if !menu.performKeyEquivalent(with: e) { window.sendEvent(e) }
        }

        // The chat: Stop shows while the agent's dots do, and sends one Esc to its chat pane.
        model.perform(.openChat)
        model.actions.setText("Stop check message", for: .chat)
        await model.actions.sendMessage(.chat, toCard: nil)
        try await waitUntil("\(AgentName.current)'s dots in the chat", timeout: .seconds(5)) { model.stopTarget(.chat, cardID: nil) == .chat }
        report.pass("Stop takes Send's place while the dots show", "after a chat message")
        pressStop()
        try await waitUntil("the Esc", timeout: .seconds(5)) { !keys().isEmpty && !model.actions.stopping.contains(.chat) }
        report.expect(keys() == [["send-key", "-s", "sandbox", "-w", "w-chat", "escape"]]
                      && model.actions.message(.composer(.chat)) == "Stopped. \(AgentName.current) got Esc in the chat window.",
                      "\u{21E7}\u{2318}. sends one Esc, to the chat pane only", "\(keys()), line \(model.actions.message(.composer(.chat)) ?? "none")")
        pressStop()
        try await waitUntil("the repeat answered", timeout: .seconds(5)) { !model.actions.stopping.contains(.chat) }
        try await Task.sleep(for: .milliseconds(300))
        report.expect(keys().count == 1 && model.actions.message(.composer(.chat)) == nil,
                      "a second press within 3 seconds sends nothing", "\(keys().count) keys, line \(model.actions.message(.composer(.chat)) ?? "none")")

        // A card: Stop shows while the note is Queued and cancels it.
        let cardID = "fx-big-brief"
        model.open(card: cardID)
        let note = Conversation.card(cardID)
        report.expect(model.stopTarget(note, cardID: cardID) == nil, "the Tell \(AgentName.midSentence) box shows Send with no note queued", "")
        model.actions.setText("Stop check note", for: note)
        await model.actions.sendMessage(note, toCard: cardID)
        try await waitUntil("the note queued", timeout: .seconds(5)) { model.stopTarget(note, cardID: cardID) == .note(cardID: cardID) }
        report.pass("Stop takes Send's place while the note shows Queued", "after a Tell \(AgentName.midSentence) note")
        pressStop()
        try await waitUntil("the note cancelled", timeout: .seconds(5)) {
            !model.actions.stopping.contains(note) && model.stopTarget(note, cardID: cardID) == nil
        }
        report.expect(model.actions.message(.composer(note)) == "Note cancelled before \(AgentName.midSentence) had it." && keys().count == 1,
                      "\u{21E7}\u{2318}. cancels a queued note and sends no key", model.actions.message(.composer(note)) ?? "no line")
        report.expect(keys().allSatisfy { $0.contains("w-chat") }, "the events pane never gets a key", "\(keys())")
    }
}
