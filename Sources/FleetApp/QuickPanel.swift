import AppKit
import FleetModel
import FleetUI
import SwiftUI

/// The floating "ask the agent" panel. It floats over every app and every Space, full-screen ones
/// included, and takes the keyboard without bringing the rest of the app forward. It has no
/// title bar: the view draws its own rounded glass, and the panel sizes itself to it.
@MainActor
final class QuickPanel {
    let panel: NSPanel
    let model: QuickCommandModel
    /// Chooses files for the paperclip. Checks answer with fixture files instead of the open panel.
    var chooseFiles: @MainActor () -> [URL] = PasteboardFiles.pick
    /// Opens an app link in the board window. The panel closes first.
    var onOpen: (AppLink) -> Void = { _ in }

    init(pasteboard: NSPasteboard = .general, submit: @escaping (String, [Attachment]) async throws -> Void) {
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: QuickCommandView.width, height: 60),
                         styleMask: [.nonactivatingPanel, .borderless],
                         backing: .buffered, defer: true)
        var close: () -> Void = {}
        model = QuickCommandModel(submit: submit, close: { close() })
        close = { [weak panel] in panel?.orderOut(nil) }
        panel.isOpaque = false
        // Dark by itself, as the board and Settings windows are, whatever the app's appearance.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // One fixed place, like Spotlight: no dragging, and no zoom from the center on show.
        panel.isMovableByWindowBackground = false
        panel.animationBehavior = .none
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        weak var weakSelf: QuickPanel?
        let view = QuickCommandView(model: model, avatar: BundleImages.avatar(points: 30), actions: PasteboardFiles.actions(pasteboard)) {
            weakSelf?.pickFiles()
        } openChat: {
            weakSelf?.openChat()
        }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host
        weakSelf = self
    }

    /// The chat button (Cmd+O): closes the panel and opens the chat in the board window.
    func openChat() {
        panel.orderOut(nil)
        onOpen(.chat)
    }

    /// The paperclip: the open panel takes the keyboard, so the panel stays up meanwhile.
    func pickFiles() {
        (panel as? KeyPanel)?.staysOpen = true
        let urls = chooseFiles()
        (panel as? KeyPanel)?.staysOpen = false
        panel.makeKeyAndOrderFront(nil)
        model.attach(PasteboardFiles.read(urls))
    }

    /// Shows the panel on the screen with the pointer (or with the key window), or hides it
    /// when it is already up.
    func toggle() {
        guard !panel.isVisible else {
            panel.orderOut(nil)
            return
        }
        let pointer = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let visible = (pointer ?? NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame else { return }
        show(on: visible)
    }

    /// Where the panel's top left goes on a screen: centered, a little above the middle, as
    /// Spotlight does. The same screen always gives the same place.
    static func anchor(on visible: NSRect) -> NSPoint {
        NSPoint(x: (visible.midX - QuickCommandView.width / 2).rounded(), y: (visible.maxY - visible.height * 0.22).rounded())
    }

    /// Shows the panel at its place on `visible`, key, with the field taking the keyboard. The
    /// size and place are set before the panel is ordered front, so it never shows anywhere
    /// else first. It grows downward from a fixed top as text is typed.
    func show(on visible: NSRect) {
        model.opened()
        let top = Self.anchor(on: visible)
        (panel as? KeyPanel)?.pinnedTop = top
        let content = panel.contentViewController?.view
        content?.layoutSubtreeIfNeeded()
        let size = content?.fittingSize ?? panel.frame.size
        panel.setFrame(NSRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height), display: false)
        panel.makeKeyAndOrderFront(nil)
        if let field = Self.field(in: panel.contentView) { panel.makeFirstResponder(field) }
    }

    private static func field(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let text = view as? NSTextView, text.isEditable { return text }
        return view.subviews.lazy.compactMap { field(in: $0) }.first
    }
}

/// A borderless non-activating panel can still take key status, so typing goes to it. Esc
/// closes it even when the field does not have the keyboard, and so does a click anywhere
/// else, as with Spotlight. Typed text stays in the model for the next open.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// Set while the file picker is up, which takes the keyboard for a while.
    var staysOpen = false
    /// The fixed top left. A size change from the content keeps the top where it is.
    var pinnedTop: NSPoint?

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var rect = frameRect
        if let top = pinnedTop { rect.origin = NSPoint(x: top.x, y: top.y - rect.height) }
        super.setFrame(rect, display: flag)
    }

    override func resignKey() {
        super.resignKey()
        if !staysOpen { orderOut(nil) }
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}
