import AppKit
import FleetModel

/// Connects the window, the notices, the unseen count and the menu bar item. The app and its
/// headless checks share it, so the checks run the same wiring.
@MainActor
enum Wiring {
    /// `board` is the board page's address now, for Open Board in Browser.
    static func connect(native: NativeBoard, board: @escaping () -> URL, store: BoardStore, attention: Attention,
                        notifier: Notifier, menuBar: MenuBarItem,
                        askChloe: @escaping () -> Void) {
        attention.onCount = { count in
            menuBar.show(count: count)
            NSApp.dockTile.badgeLabel = Unseen.badge(count)
        }
        attention.recount()
        connectNative(native, board: board, store: store, attention: attention)
        let open: (AppLink) -> Void = { [weak native] in native?.open($0) }
        notifier.onOpen = { open(AppLink($0)) }
        menuBar.questItems = { [weak store] in store?.board.map { QuestLog.top($0) } ?? [] }
        menuBar.onOpenCard = { open(.card($0)) }
        menuBar.needsYouItems = { [weak attention] in Array((attention?.needsYou() ?? []).prefix(5)) }
        menuBar.onOpenTarget = { open(AppLink($0)) }
        menuBar.onAskChloe = askChloe
        menuBar.onOpenBoard = { open(.board) }
    }

    /// The prep banners: they follow each fetch, View opens the card, and a banner and its
    /// notification clear each other. Call after `connect`, whose notification click it keeps.
    static func connectPrep(_ prep: PrepBannerController, native: NativeBoard, store: BoardStore, notifier: Notifier) {
        let clicked = notifier.onOpen
        notifier.onOpen = { [weak prep] in
            prep?.clicked($0)
            clicked($0)
        }
        let fetched = store.onFetch
        store.onFetch = { [weak prep] update in
            fetched(update)
            if case .board(let board, _, _) = update { prep?.update(board) }
        }
        prep.onShow = { [weak native] in native?.model.prepBanners = $0 }
        prep.openCard = { [weak native] in native?.open(.card($0)) }
        prep.clearNotice = { [weak notifier] in notifier?.clearDelivered($0) }
        native.model.onPrepBanner = { [weak prep] in prep?.act($0, on: $1) }
    }

    /// The native board's part: it follows the store, opening a card counts as seen, the bell
    /// lists what needs the user, and Open Board in Browser opens the board page, the one the phone
    /// uses, in the default browser.
    static func connectNative(_ native: NativeBoard, board: @escaping () -> URL, store: BoardStore, attention: Attention) {
        store.onFetch = { [weak native] update in
            switch update {
            case .board(let b, let chat, let projects): native?.apply(b, chat: chat.messages, projects: projects, chatSkipped: chat.skipped)
            case .unreachable: native?.unreachable()
            case .unreadable(let reason): native?.unreadable(reason)
            }
        }
        native.model.onOpen = { [weak attention] in attention?.opened($0) }
        attention.onNeedsYou = { [weak native] in native?.model.needsYou = $0 }
        native.model.needsYou = attention.needsYou()
        native.model.onMarkRead = { [weak attention] in attention?.markRead($0) }
        attention.showing = { [weak native] in native?.showing }
        attention.inFront = { [weak native] in native?.inFront }
        native.model.onOpenInBrowser = { [weak native] in native?.model.onOpenURL(board().absoluteString) }
    }
}
