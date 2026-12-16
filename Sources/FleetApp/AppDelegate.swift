import AppKit
import FleetAPI
import FleetModel
import FleetUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let arguments: [String]
    private let config: AppConfig
    /// Set by the app at launch. The links check sets its own off-screen board.
    var native: NativeBoard?
    private let stateFile = StateFile<Attention.Saved>.named("attention.json")
    private lazy var store = BoardStore(diff: Attention.savedDiff(stateFile))
    private let notifier = Notifier()
    private var attention: Attention?
    private var prep: PrepBannerController?
    private var menuBar: MenuBarItem?
    private var quickPanel: QuickPanel?
    private let hotkey = GlobalHotkey()
    private var trial: TrialRunner?
    private var actions: ActionStore?
    private var settings: SettingsController?
    private var settingsWindow: SettingsWindow?
    private var watchdog: HangWatchdog?
    private var decodeLog: DecodeLog?

    init(arguments: [String]) {
        self.arguments = arguments
        config = AppConfig(arguments: arguments)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Dark only, whatever macOS is set to.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        // A check copy (scripts/bundle.sh --dest) only runs checks. As the full app it would add
        // a login item, a hotkey and a menu bar item and ask for notifications under its own id.
        if Bundle.main.object(forInfoDictionaryKey: "ChloeCheckCopy") as? Bool == true,
           config.check == nil, !arguments.contains("--self-check") {
            print("This is a check copy of Chloe. It runs only with --check <name> or --self-check.")
            exit(0)
        }
        if let mode = TrialMode(arguments: arguments) {
            NSApp.setActivationPolicy(.regular)
            trial = TrialRunner(mode: mode)
            trial?.start()
            return
        }
        if let check = config.check {
            NSApp.setActivationPolicy(.accessory)
            Checks.run(check, config: config)
            return
        }
        if arguments.contains("--self-check") {
            // Reports and quits before any hotkey, menu bar item or server connection exists.
            SelfCheck.report(window: NativeBoard(placement: .offScreen, defaults: .scratch()).window)
            exit(0)
        }
        if let other = SingleInstance.otherCopy() {
            print("Chloe is already running (pid \(other)). This copy quits.")
            exit(0)
        }
        NSApp.setActivationPolicy(.regular)
        let settings = SettingsController(defaults: .standard, login: SystemLoginItem())
        self.settings = settings
        var endpoint = config.endpoint
        if !config.boardGiven { endpoint.baseURL = settings.current.boardAddress }
        let client = BoardClient(endpoint: endpoint)
        let native = NativeBoard(uploadURL: { client.uploadURL($0) })
        self.native = native
        NSApp.mainMenu = MainMenu.make(openBoard: #selector(openBoard), commands: native, openSettings: #selector(openSettings))

        let attention = Attention(store: store, notifier: notifier, file: stateFile)
        self.attention = attention
        let menuBar = MenuBarItem(autosaveName: MenuBarItem.appName)
        self.menuBar = menuBar
        let quickPanel = QuickPanel { text, files in
            try await client.postChat(text: text, files: files)
        }
        self.quickPanel = quickPanel
        quickPanel.onOpen = { [weak native] in native?.open($0) }
        let key = settings.current.quickCommand
        let status = hotkey.register(key) { quickPanel.toggle() }
        if status != noErr { print("could not register \(key.display) for the quick command (Carbon status \(status))") }
        settings.registerHotkey = { [hotkey] key in
            hotkey.unregister()
            return hotkey.register(key) { quickPanel.toggle() }
        }
        attention.allowed = { [weak settings] in settings?.current.notices.contains($0) ?? true }
        notifier.sound = settings.current.sound
        settings.changeSound = { [notifier] in notifier.sound = $0 }
        TextScale.shared.step = settings.current.textSize
        native.model.onTextSize = { [weak settings] step in settings?.change { $0.textSize = step } }
        settings.onChange = { [weak self] in self?.settingsWindow?.model.show($0) }
        Wiring.connect(native: native, board: { client.endpoint.baseURL }, store: store, attention: attention, notifier: notifier, menuBar: menuBar) {
            quickPanel.toggle()
        }
        let prep = PrepBannerController(file: .named("prep-banners.json"))
        self.prep = prep
        prep.allowed = { [weak settings] in settings?.current.notices.contains(.meetingPrep) ?? true }
        Wiring.connectPrep(prep, native: native, store: store, notifier: notifier)
        notifier.attachToSystem()
        let feed = BoardFeed(client: client, fleetRoot: config.fleetRoot)
        settings.moveBoard = { url in
            client.move(to: url)
            Task { await feed.refresh() }
        }
        native.model.onRefresh = { Task { await feed.refresh() } }
        let actions = ActionStore(client: client, signer: ApprovalKey.standard) { await feed.refresh() }
        self.actions = actions
        watch(native: native, store: store, actions: actions)
        native.connect(actions)
        store.start(feed: feed)
        native.show()
        Task { await notifier.askPermissionIfNeeded() }
    }

    /// Writes a report to Application Support/<bundle id>/hangs when the main thread stops
    /// answering for 2 seconds, with the place and the last fetches and actions. Records the
    /// board could not read go to the same folder.
    private func watch(native: NativeBoard, store: BoardStore, actions: ActionStore) {
        let watchdog = HangWatchdog(folder: HangWatchdog.standardFolder)
        self.watchdog = watchdog
        watchdog.place = { [weak native] in
            guard let model = native?.model else { return "" }
            return "view \(model.view.rawValue), selection \(model.selection.map { "\($0)" } ?? "none")"
        }
        SoundLog.shared.start(folder: HangWatchdog.standardFolder)
        let decodeLog = DecodeLog(folder: HangWatchdog.standardFolder)
        self.decodeLog = decodeLog
        let fetched = store.onFetch
        store.onFetch = { update in
            switch update {
            case .board(let b, let chat, _):
                watchdog.note("fetch: \(b.cards.count) cards, \(chat.messages.count) messages")
                decodeLog.note(b.skipped + chat.skipped)
            case .unreachable: watchdog.note("fetch: board unreachable")
            case .unreadable(let reason):
                watchdog.note("fetch: \(reason)")
                decodeLog.note([reason])
            }
            fetched(update)
        }
        actions.onRun = { watchdog.note($0) }
    }

    /// Closing the window keeps Chloe running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Clicking the Dock icon with no window open brings the board back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openBoard() }
        return true
    }

    /// chloe://card/<id>, chloe://chat and chloe://board, from any app.
    func application(_ application: NSApplication, open urls: [URL]) {
        for link in urls.compactMap(AppLink.init(url:)) { native?.open(link) }
    }

    @objc func openSettings() {
        guard let settings else { return }
        if settingsWindow == nil { settingsWindow = SettingsWindow(controller: settings) }
        settingsWindow?.show()
    }

    @objc func openBoard() {
        native?.show()
    }
}
