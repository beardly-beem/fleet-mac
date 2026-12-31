import AppKit
import FleetAPI
import FleetModel
import FleetUI
import Sandbox

/// The quick command against a sandbox server. The panel works far off every screen, and the
/// clipboard is a private pasteboard, so the user's screen and clipboard are untouched. Keys go
/// to the panel's own text field: typing, Cmd+V, Shift+Return, Return and Esc.
@MainActor
struct QuickCheck {
    func run(into report: inout CheckReport) async throws {
        let sandbox = try await Task.detached { try Sandbox.start() }.value
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: .sandbox(sandbox))

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("chloe-quick-check"))
        defer { pasteboard.releaseGlobally() }
        let quick = QuickPanel(pasteboard: pasteboard) { text, files in
            try await client.postChat(text: text, files: files)
        }

        let panel = quick.panel
        report.expect(panel.styleMask.contains(.nonactivatingPanel) && panel.canBecomeKey && panel.level == .floating
                      && panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]),
                      "panel floats over every app", "floating, joins all Spaces and full-screen apps, takes the keyboard without activating Fleet")
        report.expect(!panel.styleMask.contains(.titled) && !panel.isOpaque && panel.hasShadow, "panel looks like Spotlight",
                      "no title bar and no buttons, the view draws a rounded glass panel with a shadow")

        quick.model.opened()
        panel.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        try await waitUntil("the panel's field") { field(in: panel) != nil }
        let shots = URL(fileURLWithPath: ".build/check-app")
        try await Task.sleep(for: .milliseconds(300))
        try Snapshot.save(panel, to: shots.appending(path: "quick-after-empty.png"))
        let text = field(in: panel)!

        // A real Cmd+V key event through the app, as macOS delivers it while another app is
        // active: the panel is key, Fleet is not the active app, and the app has its menus.
        NSApp.mainMenu = MainMenu.make(openBoard: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), commands: NSObject())
        quick.show(on: Self.offScreen)
        try await waitUntil("panel is key with the field") { panel.isKeyWindow && panel.firstResponder === text }
        report.pass("the field has the keyboard when the panel shows", "panel is key and the field is first responder, Fleet active: \(NSApp.isActive)")
        pasteboard.clearContents()
        pasteboard.writeObjects([BundleImages.avatar].compactMap { $0 })
        NSApp.sendEvent(key(9, "v", command: true, window: panel))
        report.expect(!quick.model.files.isEmpty && text.string.isEmpty, "Cmd+V pastes an image as a chip",
                      "a Cmd+V key event: image \(quick.model.files.first?.data.count ?? 0) bytes as PNG, field still \"\(text.string)\"")
        pasteboard.clearContents()
        pasteboard.setString("Quick check: what is left today?", forType: .string)
        NSApp.sendEvent(key(9, "v", command: true, window: panel))
        report.expect(text.string == "Quick check: what is left today?" && quick.model.text == text.string,
                      "Cmd+V pastes text into the field", "a Cmd+V key event: field \"\(text.string)\"")

        text.keyDown(with: key(36, "\r", shift: true))
        text.insertText("Second line", replacementRange: text.selectedRange())
        report.expect(quick.model.text == "Quick check: what is left today?\nSecond line", "Shift+Return adds a line",
                      "field holds \(quick.model.text.split(separator: "\n").count) lines, nothing sent")
        try await Task.sleep(for: .milliseconds(300))
        try Snapshot.save(panel, to: shots.appending(path: "quick-after.png"))

        let start = ContinuousClock.now
        text.keyDown(with: key(36, "\r"))
        var message: ChatMessage?
        try await waitUntil("message in the chat", timeout: .seconds(3)) {
            message = try? await client.chat().messages.last { $0.text.hasPrefix("Quick check: what is left today?") }
            return message != nil
        }
        let elapsed = ContinuousClock.now - start
        report.expect(elapsed < .seconds(1) && message?.text == "Quick check: what is left today?\nSecond line",
                      "Return sends to the chat", "in the board chat \(elapsed.formatted(.units(allowed: [.milliseconds]))) after Return, both lines")
        try await waitUntil("panel clears") { quick.model.text.isEmpty && quick.model.files.isEmpty }
        report.pass("panel clears after sending", "text and image cleared, no error")

        let files = message?.files ?? []
        var detail = "\(files.count) file(s)"
        var imageOK = false
        if let path = files.first, files.count == 1 {
            var query = URLComponents(); query.queryItems = [URLQueryItem(name: "p", value: path)]
            let png = try await client.get("/api/upload?\(query.percentEncodedQuery ?? "")")
            imageOK = path.hasSuffix(".png") && png.starts(with: [0x89, 0x50, 0x4E, 0x47])
            detail = "\(URL(fileURLWithPath: path).lastPathComponent), \(png.count) bytes served back as PNG"
        }
        report.expect(imageOK, "pasted image arrives as an attachment", detail)

        panel.orderBack(nil)
        text.cancelOperation(nil)
        report.expect(!panel.isVisible, "Esc closes the panel", "panel hidden after Esc in the field")

        // A click in another window takes the key from the panel, which closes it and keeps the text.
        quick.show(on: Self.offScreen)
        try await waitUntil("panel is key again") { panel.isKeyWindow }
        text.insertText("Half a thought", replacementRange: text.selectedRange())
        let elsewhere = NSWindow(contentRect: NSRect(x: -31_000, y: -31_000, width: 100, height: 100), styleMask: [.titled],
                                 backing: .buffered, defer: false)
        elsewhere.isReleasedWhenClosed = false
        elsewhere.makeKeyAndOrderFront(nil)
        try? await waitUntil("panel closes", timeout: .seconds(2)) { !panel.isVisible }
        elsewhere.orderOut(nil)
        report.expect(!panel.isVisible && quick.model.text == "Half a thought", "a click outside closes the panel",
                      "hidden once another window took the key, \"\(quick.model.text)\" kept for the next open")
        quick.model.text = ""

        try await place(pasteboard: pasteboard, into: &report)

        let dead = BoardClient(endpoint: BoardEndpoint(baseURL: URL(string: "http://127.0.0.1:9")!, tokenFile: sandbox.tokenFile))
        let failing = QuickPanel(pasteboard: pasteboard) { text, _ in try await dead.postChat(text: text) }
        failing.model.opened()
        failing.model.text = "Keep this text"
        await failing.model.send()
        report.expect(failing.model.text == "Keep this text" && failing.model.error != nil, "errors show and keep the text",
                      "error \"\(failing.model.error ?? "none")\", text kept")

        let avatar = BundleImages.avatar(points: 30)
        let pixels = avatar?.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: 3)])?.width ?? 0
        report.expect(pixels >= 90, "avatar is sharp", "drawn from the 512 pixel picture: \(pixels) pixels across for 30 points at 3x")

        let hotkey = GlobalHotkey()
        let probe = Hotkey(key: "f19", modifiers: [.control, .option, .shift, .command])
        let status = hotkey.register(probe) {}
        hotkey.unregister()
        report.expect(status == noErr, "hotkey registers from the setting",
                      "Carbon took \(probe.display) (a probe key) with status \(status). The quick command key is \(GlobalHotkey.quickCommand.display)")
    }

    /// A screen-sized place far off every real screen, for opening the panel as the hotkey does.
    static let offScreen = NSRect(x: -31_000, y: -31_000, width: 1440, height: 900)

    /// Opens and closes a fresh panel five times, the first open included, logging every move
    /// and resize from the moment its frame is set through ordering front, the first draw and
    /// close. Then a tall entry grows it downward and clearing the text brings back one line,
    /// typed away or cleared while closed.
    private func place(pasteboard: NSPasteboard, into report: inout CheckReport) async throws {
        let quick = QuickPanel(pasteboard: pasteboard) { _, _ in }
        let panel = quick.panel
        defer { panel.orderOut(nil) }
        var log: [NSRect] = []
        let center = NotificationCenter.default
        let tokens = [NSWindow.didMoveNotification, NSWindow.didResizeNotification].map { name in
            center.addObserver(forName: name, object: panel, queue: nil) { _ in
                MainActor.assumeIsolated { log.append(panel.frame) }
            }
        }
        defer { tokens.forEach(center.removeObserver) }

        var opened: [NSRect] = []
        var moved: [String] = []
        for round in 1...5 {
            log = []
            quick.show(on: Self.offScreen)
            let shown = panel.frame
            try await Task.sleep(for: .milliseconds(300))
            panel.orderOut(nil)
            try await Task.sleep(for: .milliseconds(50))
            opened.append(shown)
            let changes = log.filter { $0 != shown } + (panel.frame != shown ? [panel.frame] : [])
            if !changes.isEmpty { moved.append("open \(round): \(changes.map { NSStringFromRect($0) })") }
        }
        let first = opened[0]
        let top = QuickPanel.anchor(on: Self.offScreen)
        report.expect(Set(opened.map(NSStringFromRect)).count == 1 && moved.isEmpty && first.minX == top.x && first.maxY == top.y,
                      "the panel opens in one place",
                      moved.isEmpty ? "5 opens and closes of a fresh panel, all at \(NSStringFromRect(first)), top left at the anchor, no move or resize from setting the frame through the first draw and close"
                                    : moved.joined(separator: "; "))

        quick.show(on: Self.offScreen)
        try await waitUntil("panel is key") { panel.isKeyWindow }
        guard let text = field(in: panel) else { throw CheckError.timedOut("the quick panel field") }
        text.insertText("one\ntwo\nthree\nfour", replacementRange: text.selectedRange())
        try? await waitUntil("panel grows", timeout: .seconds(2)) { panel.frame.height > first.height }
        let tall = panel.frame
        text.selectAll(nil)
        text.deleteBackward(nil)
        try? await waitUntil("panel shrinks", timeout: .seconds(2)) { panel.frame == first }
        let typedAway = panel.frame
        report.expect(tall.height > first.height && tall.maxY == first.maxY && typedAway == first,
                      "a cleared field is one line again",
                      "four lines grew it from \(Int(first.height)) to \(Int(tall.height)) points with the top fixed, deleting them brought back \(Int(typedAway.height))")

        text.insertText("one\ntwo\nthree\nfour", replacementRange: text.selectedRange())
        try? await waitUntil("panel grows", timeout: .seconds(2)) { panel.frame.height > first.height }
        panel.orderOut(nil)
        quick.model.text = ""
        log = []
        quick.show(on: Self.offScreen)
        let reopened = panel.frame
        try await Task.sleep(for: .milliseconds(300))
        let later = log.filter { $0 != reopened }
        report.expect(reopened == first && later.isEmpty && panel.frame == first, "the panel opens one line high",
                      "a tall entry cleared while closed, then opened: \(NSStringFromRect(reopened)), no resize after it was shown"
                      + (later.isEmpty ? "" : ", changed to \(later.map { NSStringFromRect($0) })"))
    }

    private func field(in panel: NSPanel) -> NSTextView? {
        func find(_ v: NSView) -> NSTextView? {
            if let t = v as? NSTextView, t.isEditable { return t }
            for s in v.subviews { if let t = find(s) { return t } }
            return nil
        }
        return panel.contentView.flatMap(find)
    }

    private func key(_ code: UInt16, _ chars: String, shift: Bool = false, command: Bool = false, window: NSWindow? = nil) -> NSEvent {
        var flags: NSEvent.ModifierFlags = []
        if shift { flags.insert(.shift) }
        if command { flags.insert(.command) }
        return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window?.windowNumber ?? 0, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                isARepeat: false, keyCode: code)!
    }
}
