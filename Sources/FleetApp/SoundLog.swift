import AppKit
import ObjectiveC

/// Writes every sound the app makes, or nearly makes, to `sounds.log` in the hang reports'
/// folder, so a sound the user did not expect has a source: each error beep (the key no view took,
/// its window, the first responder and the call stack) and each notice (the sound it asked
/// for). Started at launch. The checks point it at their own folder and keep the beep quiet.
@MainActor
final class SoundLog {
    static let shared = SoundLog()

    private(set) var folder: URL?
    /// For the checks: a beep is logged but not played.
    var quiet = false
    /// The last key event a window saw, to name the key behind a beep.
    var lastKey: NSEvent?
    private static var swizzled = false

    func start(folder: URL) {
        self.folder = folder
        Self.swizzleNoResponder()
    }

    /// A notice handed to Notification Center, with the sound it resolved to.
    func notice(_ id: String, sound: String) {
        write("notice \(id): sound \(sound)")
    }

    /// An error beep about to play, with where it came from.
    func beep(_ why: String) {
        let stack = Thread.callStackSymbols.dropFirst(2).prefix(12).map { line in
            line.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).joined(separator: " ")
        }
        write("beep: \(why)\n    " + stack.joined(separator: "\n    "))
    }

    private func write(_ line: String) {
        guard let folder else { return }
        let file = folder.appending(path: "sounds.log")
        let text = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: true)).prefix(12)) \(Date().formatted(.iso8601.year().month().day())) \(line)\n"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Over 1 MB the log starts again, keeping one older copy.
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1_000_000 {
                let old = folder.appending(path: "sounds.old.log")
                try? FileManager.default.removeItem(at: old)
                try FileManager.default.moveItem(at: file, to: old)
            }
            if let handle = try? FileHandle(forWritingTo: file) {
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(text.utf8))
            } else {
                try Data(text.utf8).write(to: file)
            }
        } catch {
            print("could not write the sound log: \(error)")
        }
    }

    /// AppKit plays the error sound from `noResponder(for:)` when a key reaches the end of a
    /// window's responder chain. Every window's call is routed through `chloe_noResponder`, which
    /// logs it, so the beep is caught in any window, the board's or not.
    private static func swizzleNoResponder() {
        guard !swizzled else { return }
        swizzled = true
        let cls: AnyClass = NSWindow.self
        guard let original = class_getInstanceMethod(cls, #selector(NSWindow.noResponder(for:))),
              let logged = class_getInstanceMethod(cls, #selector(NSWindow.chloe_noResponder(for:))) else { return }
        method_exchangeImplementations(original, logged)
    }
}

extension NSWindow {
    /// Runs in place of `noResponder(for:)` once `SoundLog` started (the two are exchanged, so
    /// the call inside goes to AppKit's own).
    @objc func chloe_noResponder(for eventSelector: Selector) {
        guard eventSelector == #selector(NSResponder.keyDown(with:)) else { return chloe_noResponder(for: eventSelector) }
        let log = MainActor.assumeIsolated { SoundLog.shared }
        let quiet = MainActor.assumeIsolated { () -> Bool in
            // The board's last key only when it went to this window, else the event AppKit is handling.
            let key = log.lastKey.flatMap { $0.windowNumber == windowNumber ? $0 : nil }
                ?? NSApp.currentEvent.flatMap { $0.type == .keyDown ? $0 : nil }
            let name = key.map { "key \($0.charactersIgnoringModifiers.map { $0.debugDescription } ?? "?") code \($0.keyCode) modifiers \(Self.flagNames($0.modifierFlags))" } ?? "no key event"
            let responder = firstResponder.map { String(describing: type(of: $0)) } ?? "none"
            log.beep("\(name) reached the end of \(String(describing: type(of: self))) \"\(title)\" (key \(isKeyWindow), app active \(NSApp.isActive)), first responder \(responder)")
            return log.quiet
        }
        if !quiet { chloe_noResponder(for: eventSelector) }
    }

    nonisolated static func flagNames(_ flags: NSEvent.ModifierFlags) -> String {
        let names: [(NSEvent.ModifierFlags, String)] = [(.command, "Cmd"), (.option, "Option"), (.control, "Control"), (.shift, "Shift"), (.function, "Fn")]
        let on = names.filter { flags.contains($0.0) }.map(\.1)
        return on.isEmpty ? "none" : on.joined(separator: "+")
    }
}
