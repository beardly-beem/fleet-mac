import AppKit
import FleetUI
import SwiftUI

/// Runs the four platform checks and saves a report. See `TrialMode` for what each mode does.
@MainActor
final class TrialRunner {
    private static let checkTitles: [(name: String, title: String)] = [
        ("menu_bar", "Menu bar item with a picture and a count"),
        ("hotkey", "Global hotkey \(GlobalHotkey.quickCommand.display)"),
        ("notifications", "Notification permission and a test notification"),
        ("secure_enclave", "Secure Enclave key with Touch ID"),
    ]
    private static let hotkeyWait: Duration = .seconds(180)

    private let mode: TrialMode
    private var checks: [String: TrialCheck] = [:]
    private var footer = "Running…"
    private var hosting: NSHostingController<TrialChecklistView>?
    private var window: NSWindow?
    private let menuBar = MenuBarItem(autosaveName: MenuBarItem.checkName("trial"))
    private let hotkey = GlobalHotkey()
    private var hotkeyPressed: CheckedContinuation<Bool, Never>?

    init(mode: TrialMode) {
        self.mode = mode
    }

    func start() {
        if mode != .quiet { showWindow() }
        menuBar.show(count: 3)
        let status = hotkey.register(GlobalHotkey.quickCommand) { [weak self] in self?.pressed() }
        Task { await run(hotkeyStatus: status) }
    }

    private func run(hotkeyStatus: OSStatus) async {
        // Let the menu bar lay the item out before reading where it landed.
        try? await Task.sleep(for: .seconds(1.5))
        record(menuBarCheck())
        if hotkeyStatus != noErr {
            record(TrialCheck(name: "hotkey", result: .fail, detail: "RegisterEventHotKey returned \(hotkeyStatus)"))
        } else if mode != .first {
            record(TrialCheck(name: "hotkey", result: .pass, detail: "registered (press not waited for in a \(mode.rawValue) run)"))
        }
        record(await NotificationTrial.run(mode: mode))
        record(await SecureEnclaveTrial.run(mode: mode))
        if hotkeyStatus == noErr && mode == .first {
            footer = "Now switch to another app and press \(GlobalHotkey.quickCommand.display)."
            render()
            let pressed = await waitForHotkey()
            record(TrialCheck(name: "hotkey", result: pressed ? .pass : .fail,
                              detail: pressed ? "pressed from another app and received" : "no press within 3 minutes"))
        }
        finish()
    }

    private func menuBarCheck() -> TrialCheck {
        guard let button = menuBar.item.button, button.image != nil else {
            return TrialCheck(name: "menu_bar", result: .fail, detail: "no status item button or no picture")
        }
        let frame = button.window?.frame ?? .zero
        let label = button.accessibilityLabel() ?? ""
        let place = NSScreen.screens.contains(where: { $0.frame.intersects(frame) })
            ? "shown at x \(Int(frame.minX))"
            : "created but placed off screen at x \(Int(frame.minX)), which is where a menu bar manager such as Ice keeps hidden items"
        return TrialCheck(name: "menu_bar", result: .pass, detail: "\(label) \(place)")
    }

    private func waitForHotkey() async -> Bool {
        await withCheckedContinuation { continuation in
            hotkeyPressed = continuation
            Task {
                try? await Task.sleep(for: Self.hotkeyWait)
                self.resolveHotkey(false)
            }
        }
    }

    private func pressed() {
        resolveHotkey(true)
    }

    private func resolveHotkey(_ value: Bool) {
        hotkeyPressed?.resume(returning: value)
        hotkeyPressed = nil
    }

    private func record(_ check: TrialCheck) {
        checks[check.name] = check
        render()
    }

    private func finish() {
        hotkey.unregister()
        let ordered = Self.checkTitles.compactMap { checks[$0.name] }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let report = TrialReport(mode: mode, build: build, at: Date(), checks: ordered)
        do {
            let saved = try report.save()
            print("trial report: \(saved.path)")
            footer = "Done. The results are saved. Fleet closes this window in a few seconds."
        } catch {
            print("trial report not saved: \(error)")
            footer = "Done, but the results could not be saved: \(error)"
        }
        render()
        let delay: Duration = mode == .quiet ? .zero : .seconds(6)
        Task {
            try? await Task.sleep(for: delay)
            NSApp.terminate(nil)
        }
    }

    private func showWindow() {
        let hosting = NSHostingController(rootView: checklist())
        let window = NSWindow(contentViewController: hosting)
        window.title = "Fleet platform trial"
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.hosting = hosting
        self.window = window
    }

    private func render() {
        hosting?.rootView = checklist()
    }

    private func checklist() -> TrialChecklistView {
        let rows = Self.checkTitles.map { entry -> TrialRow in
            guard let check = checks[entry.name] else {
                return TrialRow(title: entry.title, state: .waiting, detail: "waiting")
            }
            let state: TrialRow.State = switch check.result {
            case .pass: .passed
            case .fail: .failed
            case .skipped: .skipped
            }
            return TrialRow(title: entry.title, state: state, detail: check.detail)
        }
        let heading = mode == .rebuild ? "Fleet trial after a rebuild" : "Fleet platform trial"
        return TrialChecklistView(heading: heading, rows: rows, footer: footer)
    }
}
