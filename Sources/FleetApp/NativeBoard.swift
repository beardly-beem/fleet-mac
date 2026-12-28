import AppKit
import FleetModel
import FleetUI
import SwiftUI

/// The native board window: SwiftUI views over a `BoardModel`, fed by the store. Key presses
/// go through the shortcut list in FleetModel, the same list the menus are built from.
@MainActor
final class NativeBoard: NSObject {
    enum Placement { case onScreen, offScreen }

    let model: BoardModel
    let window: NSWindow
    private let defaults: UserDefaults
    private let placement: Placement
    /// The sidebar's key hints while Command is held.
    private(set) var keyHints: KeyHints?
    /// Whether the mouse button is down. A check plays it to drag the Tell panel's edge off screen.
    var mouseIsDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 == 1 }

    static let viewKey = "board-view"
    static let chatSeenKey = "chat-seen"
    static let tellChloeWidthKey = "tell-chloe-width"

    /// `pasteboard` is where Cmd+V in a box to the agent reads from, and `chooseFiles` answers the
    /// paperclip. Checks pass a private pasteboard and fixture files.
    init(placement: Placement = .onScreen, defaults: UserDefaults = .standard,
         copy: @escaping @MainActor @Sendable (String) -> Void = NativeBoard.copyToPasteboard,
         openURL: @escaping @MainActor @Sendable (URL) -> Void = { NSWorkspace.shared.open($0) },
         pasteboard: NSPasteboard = .general, chooseFiles: @escaping @MainActor () -> [URL] = PasteboardFiles.pick,
         uploadURL: @escaping @MainActor @Sendable (String) -> URL? = { _ in nil }) {
        self.defaults = defaults
        self.placement = placement
        model = BoardModel(view: defaults.string(forKey: Self.viewKey).flatMap(BoardView.init(rawValue:)),
                           chatSeen: defaults.string(forKey: Self.chatSeenKey))
        let width = defaults.double(forKey: Self.tellChloeWidthKey)
        if TellChloeWidth.range.contains(width) { model.tellChloeWidth = width }
        let frame = NSRect(x: 0, y: 0, width: 1400, height: 880)
        switch placement {
        case .onScreen:
            window = KeyRoutingWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                      backing: .buffered, defer: false)
            window.setFrameAutosaveName("NativeBoard")
            if window.frame.origin == .zero { window.center() }
        case .offScreen:
            // The same titled window, toolbar and all, far off every screen.
            let offScreen = KeyRoutingWindow(contentRect: frame.offsetBy(dx: -30_000, dy: -30_000),
                                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                             backing: .buffered, defer: false)
            offScreen.staysOffScreen = true
            offScreen.setFrameOrigin(KeyRoutingWindow.offScreenOrigin)
            window = offScreen
        }
        super.init()
        window.title = "\(AgentName.current)'s board"
        // No title in the title bar. The title stays for the Window menu and Mission Control.
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        weak var weakModel: BoardModel?
        let actions = PasteboardFiles.actions(pasteboard, open: { target in
            switch target {
            case .card(let id): weakModel?.open(card: id)
            case .url(let s): if let url = URL(string: s) { openURL(url) }
            }
        }, copy: copy, uploadURL: uploadURL)
        let host = NSHostingController(rootView: BoardRootView(model: model, avatar: BundleImages.avatar(points: 24), actions: actions))
        host.sceneBridgingOptions = [.toolbars, .title]
        window.contentViewController = host
        window.setContentSize(frame.size)
        weakModel = model
        keyHints = KeyHints(model: model, window: window)
        (window as? KeyRoutingWindow)?.onSwipe = { [weak self] back in self?.swiped(back: back) }
        // The mouse's back and forward buttons, as Cmd+[ and Cmd+]. A mouse button means
        // nothing to a text box, so they work while one has the cursor too.
        (window as? KeyRoutingWindow)?.onSideButton = { [weak self] back in self?.model.perform(back ? .back : .forward) ?? false }
        (window as? KeyRoutingWindow)?.route = { [weak self] key, modifiers, typing in
            guard let self, let command = Shortcuts.command(for: key, modifiers: modifiers, typing: typing,
                                                             snoozePicking: model.snoozePicking) else { return false }
            // Keys with Cmd, Option or Control are the menus' to handle, unless no menu item shows
            // them (Ctrl+K).
            guard modifiers.isDisjoint(with: [.command, .option, .control]) || !Shortcuts.inMenu(key, modifiers: modifiers) else { return false }
            // Esc in a text box: the box gives up the keyboard, so plain keys are shortcuts again.
            // Search, the help sheet and the snooze picker keep their own Esc.
            if typing, command == .focusList, model.search == nil, !model.showingHelp, !model.pickingTime, !model.snoozePicking {
                model.leaveTextBox()
                self.window.makeFirstResponder(nil)
                return true
            }
            return model.perform(command)
        }
        model.onView = { [weak defaults] in defaults?.set($0.rawValue, forKey: Self.viewKey) }
        model.onChatSeen = { [weak defaults] in defaults?.set($0, forKey: Self.chatSeenKey) }
        model.onTellChloeWidth = { [weak defaults] in defaults?.set(Double($0), forKey: Self.tellChloeWidthKey) }
        watchTellChloeWidth()
        model.onCopy = copy
        model.onOpenURL = { if let url = URL(string: $0) { openURL(url) } }
        model.onAttach = { [weak model] conversation in
            model?.actions.attach(PasteboardFiles.read(chooseFiles()), to: conversation)
        }
    }

    /// Card actions and chat messages go out through the store.
    func connect(_ store: ActionStore) {
        store.seen = { [weak model] in model?.lists?.board }
        model.actions.runner = { [weak store] action, cardID in
            await store?.run(action, on: cardID) ?? .failed("The app is shutting down.")
        }
        model.actions.chatRunner = { [weak store] text, files in
            await store?.postChat(text: text, files: files) ?? .failed("The app is shutting down.")
        }
        model.actions.stopRunner = { [weak store] target in
            // A stop with nothing to say (an ignored repeat) answers nil, so no ?? here.
            guard let store else { return "The app is shutting down." }
            return await store.stop(target)
        }
    }

    func show() {
        guard placement == .onScreen else {
            window.orderBack(nil)
            return
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// A new board or chat from the store.
    func apply(_ board: BoardSnapshot, chat: [ChatMessage], projects: ProjectsState? = nil, chatSkipped: [String] = []) {
        model.apply(board: board, chat: chat, projects: projects, chatSkipped: chatSkipped)
        window.title = model.lists?.windowTitle ?? "\(AgentName.current)'s board"
        if let target = pending {
            pending = nil
            open(target)
        }
    }

    func unreadable(_ reason: String) {
        model.unreadable(reason)
    }

    func unreachable() {
        model.unreachable()
    }

    /// The card or the chat on screen, for the unseen count.
    var showing: BoardTarget? {
        guard window.occlusionState.contains(.visible) || placement == .offScreen else { return nil }
        switch model.selection {
        case .card(let id): return .card(id)
        case .chat: return .chat
        default: return nil
        }
    }

    /// The card or the chat in front of the user: Fleet is the active app and the board is its key window.
    var inFront: BoardTarget? {
        guard placement == .offScreen || (NSApp.isActive && window.isKeyWindow) else { return nil }
        return showing
    }

    /// Shows the window with a card or the chat selected.
    func open(_ link: AppLink) {
        open(link.target)
    }

    /// A card or the chat asked for before the first fetch, as when a notification click
    /// launches the app. It opens with the first board.
    private(set) var pending: BoardTarget?

    func open(_ target: BoardTarget?) {
        show()
        guard model.lists != nil else {
            pending = target
            return
        }
        switch target {
        case .card(let id): model.open(card: id)
        case .chat: model.openChat()
        case nil: break
        }
    }

    /// A board command from the menus.
    @objc func performShortcut(_ sender: NSMenuItem) {
        guard Shortcuts.all.indices.contains(sender.tag) else { return }
        let command = Shortcuts.all[sender.tag].command
        // Back and Forward leave a text box alone: Cmd+[ and Cmd+] there do nothing. Their
        // menu items stay on, since a switched-off item plays the error sound.
        if typing, command == .back || command == .forward { return }
        model.perform(command)
        // Cmd+R that closed the Tell panel: its box gives up the keyboard with the panel.
        if command == .replyToChloe, !model.showInspector, window.firstResponder is NSTextView { window.makeFirstResponder(nil) }
    }

    private var typing: Bool { (window as? KeyRoutingWindow)?.isTyping ?? false }

    /// A trackpad swipe: left goes back, right goes forward, as in Safari.
    func swiped(back: Bool) {
        guard !typing else { return }
        model.perform(back ? .back : .forward)
    }

    static func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension NativeBoard {
    /// Follows the Tell panel's column after each layout: its width keeps the title bar's pill clear
    /// of it, also at each step of the panel's slide in and out, and the user's drag of its left
    /// edge is saved. The width comes from AppKit here, not from a SwiftUI reader on the column,
    /// which would hide the column's width limits and feed the pill back into the column's layout.
    func watchTellChloeWidth() {
        NotificationCenter.default.addObserver(forName: NSSplitView.didResizeSubviewsNotification, object: nil, queue: .main) { [weak self] note in
            let split = note.object as? NSSplitView
            MainActor.assumeIsolated {
                guard let self, let split, split.window === self.window, let pane = Self.tellChloePane(split) else { return }
                Self.hideSystemGlass(in: pane)
                // A collapsed pane can keep its last frame while hidden.
                let width = pane.isHidden ? 0 : pane.frame.width
                if abs(self.model.inspectorWidth - width) >= 1 { self.model.inspectorWidth = width }
                // SwiftUI moves the same divider when it lays the panel out or slides it in, so a
                // resize is the user's drag only while the mouse button is down and the window itself
                // is not being resized.
                guard self.mouseIsDown(), !self.window.inLiveResize, self.model.inspectorAvailable else { return }
                self.model.tellChloeDragged(to: width)
            }
        }
    }

    /// The Tell panel's pane: the last one of the split view whose last item is the inspector.
    static func tellChloePane(_ split: NSSplitView) -> NSView? {
        guard (split.delegate as? NSSplitViewController)?.splitViewItems.last?.behavior == .inspector else { return nil }
        return split.arrangedSubviews.last
    }

    /// macOS puts its own glass under an inspector: edge to edge, with a bright line down its
    /// leading edge on a real display. The Tell panel draws the sidebar's floating glass instead
    /// (`sidePanel`), and glass inside glass loses its fill on a real display. So the system's
    /// glass is hidden and the Tell panel's view moves out of it, pinned to the same place. Run on
    /// every split layout, because AppKit can build the pane again.
    static func hideSystemGlass(in pane: NSView) {
        for case let glass as NSGlassEffectView in pane.subviews where !glass.isHidden {
            guard let content = glass.contentView else { continue }
            glass.contentView = nil
            glass.isHidden = true
            content.translatesAutoresizingMaskIntoConstraints = false
            pane.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: glass.leadingAnchor), content.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
                content.topAnchor.constraint(equalTo: glass.topAnchor), content.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            ])
        }
    }
}

/// Routes plain key presses (arrows, Return, Esc, Tab, digits) to the board before SwiftUI or a
/// menu sees them. A text field being typed in keeps its keys.
final class KeyRoutingWindow: NSWindow {
    var route: (Key, KeyModifiers, Bool) -> Bool = { _, _, _ in false }
    /// A check window: AppKit would otherwise pull a titled window back onto a screen.
    var staysOffScreen = false

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        staysOffScreen ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    /// Where a check window lives: far left of and below every screen.
    static let offScreenOrigin = NSPoint(x: -30_000, y: -30_000)

    /// A check window keeps its size changes and never its moves. AppKit places a new window on
    /// a screen before `staysOffScreen` is set, and again when the content changes size, so
    /// every frame is pinned back off screen here.
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var frame = frameRect
        if staysOffScreen { frame.origin = Self.offScreenOrigin }
        super.setFrame(frame, display: flag)
    }

    override func setFrameOrigin(_ point: NSPoint) {
        super.setFrameOrigin(staysOffScreen ? Self.offScreenOrigin : point)
    }

    override func setFrameTopLeftPoint(_ point: NSPoint) {
        if staysOffScreen { setFrameOrigin(point) } else { super.setFrameTopLeftPoint(point) }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// A swipe to go back (true) or forward (false).
    var onSwipe: (Bool) -> Void = { _ in }
    /// The mouse's back (true) or forward (false) button. Returns whether it was used.
    var onSideButton: (Bool) -> Bool = { _ in false }

    /// Back for the mouse's button 4 (number 3), forward for button 5 (number 4), else nil.
    static func sideButton(_ event: NSEvent) -> Bool? {
        guard event.type == .otherMouseDown else { return nil }
        switch event.buttonNumber {
        case 3: return true
        case 4: return false
        default: return nil
        }
    }

    /// A check sets this to hear of every key that would play the error sound, and the check
    /// stays quiet: the sound is not played.
    var onUnhandledKey: ((NSEvent?) -> Void)?
    private var lastKey: NSEvent?

    /// A key no view took ends here, and AppKit would play the error sound. The board has no
    /// use for a plain key it does not route (a letter, Space, Left, Right, Delete, Page Down,
    /// Home), so it lets those go quietly. A key with Command, Option or Control still sounds.
    override func noResponder(for eventSelector: Selector) {
        guard eventSelector == #selector(NSResponder.keyDown(with:)) else { return super.noResponder(for: eventSelector) }
        if let lastKey, lastKey.modifierFlags.isDisjoint(with: [.command, .option, .control]) { return }
        if let onUnhandledKey { onUnhandledKey(lastKey) } else { super.noResponder(for: eventSelector) }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown { lastKey = event; SoundLog.shared.lastKey = event }
        if event.type == .keyDown, let key = Self.key(event), route(key, Self.modifiers(event), isTyping) { return }
        if event.type == .scrollWheel, trackSwipe(event) { return }
        if let back = Self.sideButton(event), onSideButton(back) { return }
        super.sendEvent(event)
    }

    /// Two fingers sideways on the trackpad, as in Safari: right goes back, left forward. Not
    /// over something that scrolls sideways itself, such as a wide table.
    private func trackSwipe(_ event: NSEvent) -> Bool {
        guard event.phase == .began, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 2,
              !scrollsSideways(at: event.locationInWindow) else { return false }
        var done = false
        event.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount], dampenAmountThresholdMin: -1, max: 1) { [weak self] amount, _, complete, _ in
            guard complete, !done, amount != 0 else { return }
            done = true
            self?.onSwipe(amount > 0)
        }
        return true
    }

    private func scrollsSideways(at point: NSPoint) -> Bool {
        var view = contentView?.hitTest(contentView?.convert(point, from: nil) ?? point)
        while let v = view {
            if let scroll = v as? NSScrollView, let doc = scroll.documentView, doc.frame.width > scroll.contentSize.width + 1 { return true }
            view = v.superview
        }
        return false
    }

    /// The three-finger swipe, when System Settings has that one on.
    override func swipe(with event: NSEvent) {
        if event.deltaX != 0 { onSwipe(event.deltaX > 0) } else { super.swipe(with: event) }
    }

    /// True while a text field or editor has the keyboard.
    var isTyping: Bool {
        (firstResponder as? NSTextView)?.isEditable == true
    }

    static func key(_ event: NSEvent) -> Key? {
        switch event.keyCode {
        case 126: return .up
        case 125: return .down
        case 36, 76: return .return
        case 53: return .escape
        case 48: return .tab
        default:
            guard let c = event.charactersIgnoringModifiers?.lowercased(), c.count == 1 else { return nil }
            return .character(c)
        }
    }

    static func modifiers(_ event: NSEvent) -> KeyModifiers {
        var m: KeyModifiers = []
        let f = event.modifierFlags
        if f.contains(.command) { m.insert(.command) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.control) { m.insert(.control) }
        return m
    }
}
