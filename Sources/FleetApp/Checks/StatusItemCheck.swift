import AppKit

/// Fleet's menu bar item as the app makes it at launch: it is in the system status bar, visible
/// and on screen (a new item starts near the right, never in a menu bar tool's hidden part),
/// with the agent's picture and a menu, under its own name. The check's item has a check name, and
/// no check or trial build uses the app's name, so a check run can never move or hide the user's item.
@MainActor
struct StatusItemCheck {
    func run(into report: inout CheckReport) async throws {
        let name = MenuBarItem.checkName("status-item")
        let menuBar = MenuBarItem(autosaveName: name)
        defer { NSStatusBar.system.removeStatusItem(menuBar.item) }
        try await Task.sleep(for: .milliseconds(300))
        let item = menuBar.item
        let window = item.button?.window
        let place = window.map { "at x \(Int($0.frame.minX)) on a \(NSScreen.screens.map { "\(Int($0.frame.width))" }.joined(separator: " and ")) point menu bar" } ?? "no window"
        let onScreen = window.map { w in NSScreen.screens.contains { $0.frame.intersects(w.frame) } } ?? false
        report.expect(item.isVisible && item.button?.image != nil && item.menu != nil && onScreen && item.autosaveName == name,
                      "the menu bar item exists after launch",
                      "visible \(item.isVisible), picture \(item.button?.image != nil), menu \(item.menu != nil), \(place), saved as \(item.autosaveName ?? "none")")
        let names = ["menubar", "links", "trial", "status-item"].map(MenuBarItem.checkName)
        report.expect(!names.contains(MenuBarItem.appName) && !MenuBarItem.appName.hasPrefix(MenuBarItem.checkName("")),
                      "checks never use the app's menu bar item", "the app saves its item as \(MenuBarItem.appName), checks as \(MenuBarItem.checkName("<check>"))")
    }
}
