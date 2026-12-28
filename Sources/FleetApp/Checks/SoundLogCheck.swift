import AppKit
import FleetModel
import Foundation
import UserNotifications

/// The user heard macOS sounds he did not trigger (2026-12-08). Every beep and every notice now
/// leaves a line in sounds.log with its source, and no notice falls back to the Mac's default
/// tone unless the user picked it. The beeps are logged here but kept quiet.
@MainActor
struct SoundLogCheck {
    func run(into report: inout CheckReport) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "chloe-sound-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = SoundLog.shared
        log.start(folder: folder)
        log.quiet = true
        defer { log.quiet = false }
        func lines() -> String { (try? String(contentsOf: folder.appending(path: "sounds.log"), encoding: .utf8)) ?? "" }

        // A key with Command that nothing takes, in the board's window and in a plain window.
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let window = rig.native.window
        func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags, in w: NSWindow) {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                           isARepeat: false, keyCode: code) else { return }
            w.sendEvent(e)
        }
        key("j", 38, [.command, .shift], in: window)
        key("x", 7, [], in: window)
        let plain = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        plain.title = "plain"
        plain.orderBack(nil)
        defer { plain.close() }
        key("k", 40, [.control], in: plain)
        let text = lines()
        let beeps = text.components(separatedBy: "\n").filter { $0.contains("beep:") }
        report.expect(beeps.count == 2 && beeps[0].contains("\"j\"") && beeps[0].contains("Cmd+Shift") && beeps[0].contains("KeyRoutingWindow")
                      && !beeps[1].contains("\"x\"") && beeps[1].contains("NSWindow \"plain\"") && text.contains("    "),
                      "every error beep is logged with its key, window and stack",
                      "\(beeps.count) beeps logged (Cmd+Shift+J in the board, Control+K in a plain window; a plain x makes none): "
                      + beeps.map { String($0.drop { $0 != "k" && $0 != "n" }.prefix(110)) }.joined(separator: " | "))

        // Notices: the picked chime by name, nothing when it cannot be found, the Mac's tone only when picked.
        var sent: [UNNotificationRequest] = []
        var results: [String] = []
        for sound in NoticeSound.allCases {
            for found in [true, false] {
                let notifier = Notifier(deliver: { sent.append($0) }, chimeName: { s in found ? s.installedName(digest: "00ff00ff") : nil })
                notifier.sound = sound
                notifier.post(Notice(id: "sound-\(sound.rawValue)-\(found)", title: "t", body: "b", target: nil))
                let s = sent.last?.content.sound
                let ok = sound == .system ? s == .default : (found ? (s != nil && s != .default) : s == nil)
                results.append("\(sound.rawValue)\(found ? "" : " missing"): \(s == nil ? "none" : s == .default ? "default" : "named")\(ok ? "" : " WRONG")")
            }
        }
        let noticeLines = lines().components(separatedBy: "\n").filter { $0.contains("notice sound-") }
        report.expect(!results.contains { $0.hasSuffix("WRONG") } && noticeLines.count == results.count,
                      "a notice plays its chime or nothing, the Mac's tone only when picked, and each is logged",
                      results.joined(separator: ", ") + "; \(noticeLines.count) notice lines in the log")
    }
}
