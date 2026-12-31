import AppKit
import FleetModel
import FleetUI

/// The agent in the menu bar with the bell's count, and the app's menu: what needs the user, newest
/// first (the title bar bell's list), the top of today's Quest log, Ask the agent, Open
/// Board and Quit. The menu is built each time it opens.
@MainActor
final class MenuBarItem: NSObject, NSMenuDelegate {
    let item: NSStatusItem
    /// The app's own item. macOS (and menu bar tools such as Ice) keep an item's place and
    /// visibility in the app's defaults under this name. The check and trial builds share the
    /// app's bundle id, so they use other names and can never move or hide the user's item.
    static let appName = "chloe-menu-bar"
    static func checkName(_ check: String) -> String { "chloe-check-\(check)" }
    var needsYouItems: () -> [Unseen.Entry] = { [] }
    var onOpenTarget: (BoardTarget?) -> Void = { _ in }
    var questItems: () -> [(card: String, title: String)] = { [] }
    var onOpenCard: (String) -> Void = { _ in }
    var onAskChloe: () -> Void = {}
    var onOpenBoard: () -> Void = {}
    private let avatar = BundleImages.avatar

    /// Where a new item goes, in points from the right edge of the menu bar. macOS puts an item
    /// it has never seen at the far left, which a menu bar tool such as Ice counts as hidden. This
    /// puts it near the right instead, the first time only, so a moved item stays where the user put it.
    static let firstPosition = 400

    init(autosaveName: String, defaults: UserDefaults = .standard) {
        let key = "NSStatusItem Preferred Position \(autosaveName)"
        if defaults.object(forKey: key) == nil { defaults.set(Self.firstPosition, forKey: key) }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        item.autosaveName = autosaveName
        item.isVisible = true
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        show(count: 0)
    }

    func show(count: Int) {
        item.button?.image = MenuBarImage.make(avatar: avatar, badge: Unseen.badge(count))
        item.button?.setAccessibilityLabel(count == 0 ? AgentName.current : "\(AgentName.current), \(count) need you")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let needs = needsYouItems()
        if !needs.isEmpty {
            menu.addItem(NSMenuItem.sectionHeader(title: "Needs you"))
            for entry in needs {
                let item = NSMenuItem(title: entry.title, action: #selector(openTarget(_:)), keyEquivalent: "")
                item.subtitle = entry.kind
                item.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)
                item.target = self
                item.representedObject = Self.box(entry.target)
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        let quest = questItems()
        if !quest.isEmpty {
            menu.addItem(NSMenuItem.sectionHeader(title: "Quest log"))
            for entry in quest {
                let item = NSMenuItem(title: entry.title, action: #selector(openCard(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.card
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        menu.addItem(action("Ask \(AgentName.midSentence)…", #selector(askChloe)))
        menu.addItem(action("Open Board", #selector(openBoard)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Fleet", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    /// Menu items hold their target as an app link string.
    static func box(_ target: BoardTarget?) -> String { AppLink(target).url.absoluteString }

    @objc private func openTarget(_ sender: NSMenuItem) {
        if let text = sender.representedObject as? String, let url = URL(string: text), let link = AppLink(url: url) {
            onOpenTarget(link.target)
        }
    }

    @objc private func openCard(_ sender: NSMenuItem) {
        if let card = sender.representedObject as? String { onOpenCard(card) }
    }

    @objc private func askChloe() { onAskChloe() }
    @objc private func openBoard() { onOpenBoard() }
}
