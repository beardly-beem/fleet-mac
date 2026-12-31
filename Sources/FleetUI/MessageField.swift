import AppKit
import SwiftUI

/// A borderless field for writing to the agent that grows with its text, used by the quick command,
/// the chat and the Tell panel. Return sends, Shift+Return adds a line, Cmd+Return also sends.
/// Cmd+V and dropped files go to the caller, so an image or a file becomes an attachment.
struct MessageField: NSViewRepresentable {
    struct Style {
        var fontSize: CGFloat
        var lineHeight: CGFloat
        var maxHeight: CGFloat
        var takesFocusOnAppear: Bool

        static let quick = Style(fontSize: 22, lineHeight: 30, maxHeight: 160, takesFocusOnAppear: true)
        /// The chat and the Tell panel box, at the app's text size: 15 point at the default step.
        @MainActor static var board: Style {
            Style(fontSize: Fonts.size(15), lineHeight: Fonts.size(21), maxHeight: Fonts.size(190), takesFocusOnAppear: false)
        }
    }

    @Binding var text: String
    @Binding var height: CGFloat
    var style: Style
    /// Return was pressed, with or without Shift. True when it was handled (sent).
    var onReturn: (_ shift: Bool) -> Bool
    /// Cmd+V. Returns the text to paste, or nil when the clipboard went in as attachments.
    var onPaste: () -> String?
    var onCancel: () -> Void = {}
    /// Files dropped on the field.
    public var onDrop: ([URL]) -> Void = { _ in }
    /// The field took or lost the keyboard.
    var onFocus: (Bool) -> Void = { _ in }
    /// Each new value other than 0 asks the field to take the keyboard, also when the field
    /// is new (Cmd+. opens the chat and its box in one go).
    var focusRequest: Int = 0

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        let view = MessageTextView(frame: scroll.contentView.bounds)
        view.autoresizingMask = [.width]
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.lineFragmentPadding = 0
        view.textContainerInset = .zero
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.font = .systemFont(ofSize: style.fontSize)
        view.textColor = .labelColor
        view.insertionPointColor = .controlAccentColor
        view.delegate = context.coordinator
        view.registerForDraggedTypes([.fileURL])
        scroll.documentView = view
        context.coordinator.view = view
        context.coordinator.focusRequest = focusRequest
        if style.takesFocusOnAppear || focusRequest != 0 { Self.takeKeyboard(view) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = context.coordinator.view else { return }
        if view.string != text {
            view.string = text
            // Measured on the next turn: a height set during a view update is dropped.
            let coordinator = context.coordinator
            DispatchQueue.main.async { coordinator.measure() }
        }
        view.onReturn = onReturn
        view.onPaste = onPaste
        view.onCancel = onCancel
        view.onDrop = onDrop
        view.onFocus = onFocus
        if view.font?.pointSize != style.fontSize {
            view.font = .systemFont(ofSize: style.fontSize)
            let coordinator = context.coordinator
            DispatchQueue.main.async { coordinator.measure() }
        }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            if focusRequest != 0 { Self.takeKeyboard(view) }
        }
    }

    /// Makes the view first responder once it is in a window and shown. A new view, or one in
    /// a panel that is sliding back in, may need a while: it tries every 25 ms for 2 seconds.
    /// Counting run loop turns instead gave up within a few milliseconds while the Tell panel was
    /// still opening, so the reopened box had no cursor and the next Cmd+R only focused it.
    private static func takeKeyboard(_ view: NSView, tries: Int = 80, delay: Double = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            // A text field being typed in (the Cmd+K search) keeps the keyboard: a late or
            // repeated ask from a box never takes it from there.
            if let editor = view.window?.firstResponder as? NSTextView, editor.isFieldEditor { return }
            if let window = view.window, !view.isHiddenOrHasHiddenAncestor, !view.visibleRect.isEmpty { window.makeFirstResponder(view) }
            else if tries > 0 { takeKeyboard(view, tries: tries - 1, delay: 0.025) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MessageField
        weak var view: MessageTextView?
        var focusRequest = 0

        init(parent: MessageField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            parent.text = view.string
            measure()
        }

        func measure() {
            guard let view, let layout = view.layoutManager, let container = view.textContainer else { return }
            layout.ensureLayout(for: container)
            // An empty box is one line high, whatever the layout keeps from earlier text.
            let used = view.string.isEmpty ? 0 : ceil(layout.usedRect(for: container).height)
            let height = min(parent.style.maxHeight, max(parent.style.lineHeight, used))
            if height != parent.height { parent.height = height }
        }
    }
}

/// Public so checks can find the box on screen and play a drop on it.
public final class MessageTextView: NSTextView {
    var onReturn: (Bool) -> Bool = { _ in false }
    var onPaste: () -> String? = { nil }
    var onCancel: () -> Void = {}
    public var onDrop: ([URL]) -> Void = { _ in }
    var onFocus: (Bool) -> Void = { _ in }

    public override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, onReturn(event.modifierFlags.contains(.shift)) { return }
        super.keyDown(with: event)
    }

    public override func insertNewline(_ sender: Any?) {
        // Shift+Return arrives here as well: a line break in the text, never a send.
        insertText("\n", replacementRange: selectedRange())
    }

    public override func paste(_ sender: Any?) {
        if let text = onPaste() { insertText(text, replacementRange: selectedRange()) }
    }

    /// Cmd+V and Cmd+Return are handled here, before any menu. The quick command panel takes
    /// the keyboard without making Fleet the active app, so the Edit menu may never see the key.
    /// And a plain text view greys out Paste when the clipboard holds only an image, which this
    /// field takes as an attachment.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "v" {
            paste(nil)
            return true
        }
        if mods == .command, event.keyCode == 36 || event.keyCode == 76, onReturn(false) { return true }
        return super.performKeyEquivalent(with: event)
    }

    public override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(paste(_:)) || super.validateUserInterfaceItem(item)
    }

    public override func cancelOperation(_ sender: Any?) {
        onCancel()
    }

    public override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus(true) }
        return took
    }

    public override func resignFirstResponder() -> Bool {
        let gave = super.resignFirstResponder()
        if gave { onFocus(false) }
        return gave
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        onDrop(urls)
        return true
    }
}
