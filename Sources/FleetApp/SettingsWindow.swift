import AppKit
import Carbon.HIToolbox
import FleetModel
import FleetUI
import SwiftUI

/// Makes each setting take effect at once and keeps it in the app's defaults.
@MainActor
final class SettingsController {
    private(set) var current: AppSettings
    private let defaults: UserDefaults
    private let login: LoginItem
    /// Registers the quick command's hotkey, replacing the one before. Returns the Carbon status.
    var registerHotkey: (Hotkey) -> OSStatus = { _ in noErr }
    var moveBoard: (URL) -> Void = { _ in }
    var changeSound: (NoticeSound) -> Void = { _ in }
    var changeTextSize: (Int) -> Void = { TextScale.shared.step = $0 }
    /// Why macOS would take a key first. The app asks the system's own shortcut list.
    var systemClash: (Hotkey) -> String? = { GlobalHotkey.systemClash($0) }

    init(defaults: UserDefaults, login: LoginItem) {
        self.defaults = defaults
        self.login = login
        current = AppSettings { defaults.object(forKey: $0) }
        for key in AppSettings.Key.retired { defaults.removeObject(forKey: key) }
    }

    /// A change made outside the Settings window, such as a zoom from the board's keys. The
    /// window, when open, shows it.
    func change(_ edit: (inout AppSettings) -> Void) {
        var next = current
        edit(&next)
        guard next != current else { return }
        _ = apply(old: current, new: next)
        onChange(current)
    }

    var onChange: (AppSettings) -> Void = { _ in }

    func apply(old: AppSettings, new: AppSettings) -> SettingsModel.Feedback {
        var f = SettingsModel.Feedback()
        var kept = new
        if new.quickCommand != old.quickCommand {
            let clash = systemClash(new.quickCommand)
            let status = clash == nil ? registerHotkey(new.quickCommand) : OSStatus(eventHotKeyExistsErr)
            if let clash {
                kept.quickCommand = old.quickCommand
                f.hotkey = clash + " \(old.quickCommand.display) still opens the quick command."
                f.hotkeyFailed = true
            } else if status == noErr {
                f.hotkey = "\(new.quickCommand.display) opens the quick command."
            } else {
                _ = registerHotkey(old.quickCommand)
                kept.quickCommand = old.quickCommand
                f.hotkey = status == OSStatus(eventHotKeyExistsErr)
                    ? "Another app already uses \(new.quickCommand.display). \(old.quickCommand.display) still opens the quick command."
                    : "macOS refused \(new.quickCommand.display) (status \(status)). \(old.quickCommand.display) still opens the quick command."
                f.hotkeyFailed = true
            }
        }
        if new.launchAtLogin != old.launchAtLogin {
            do {
                f.login = try login.set(new.launchAtLogin)
            } catch {
                kept.launchAtLogin = old.launchAtLogin
                f.login = "Could not change it: \(error.localizedDescription)"
                f.loginFailed = true
            }
        }
        if new.boardAddress != old.boardAddress {
            moveBoard(new.boardAddress)
            f.board = "Reading the board at \(new.boardAddress.absoluteString)."
        }
        current = kept
        if new.sound != old.sound { changeSound(new.sound) }
        if new.textSize != old.textSize { changeTextSize(new.textSize) }
        for (key, value) in kept.stored { defaults.set(value, forKey: key) }
        return f
    }
}

/// The Settings window (Cmd+,). Closing it keeps every change.
@MainActor
final class SettingsWindow {
    let window: NSWindow
    let model: SettingsModel
    private var monitor: Any?

    init(controller: SettingsController) {
        model = SettingsModel(settings: controller.current, play: ChimePlayer.play) { [weak controller] old, new in
            controller?.apply(old: old, new: new) ?? SettingsModel.Feedback()
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 520), styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
        window.title = "Chloe Settings"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentViewController = NSHostingController(rootView: SettingsView(model: model))
        window.center()
        // While recording, the next key press is the new hotkey and never reaches the window.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.model.recording, event.window === self.window else { return event }
            self.model.record(event.keyCode == UInt16(kVK_Escape) ? nil : Self.hotkey(event))
            return nil
        }
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    static func hotkey(_ event: NSEvent) -> Hotkey? {
        var m: Hotkey.Modifiers = []
        if event.modifierFlags.contains(.control) { m.insert(.control) }
        if event.modifierFlags.contains(.option) { m.insert(.option) }
        if event.modifierFlags.contains(.shift) { m.insert(.shift) }
        if event.modifierFlags.contains(.command) { m.insert(.command) }
        return Hotkey(keyCode: UInt32(event.keyCode), modifiers: m)
    }
}
