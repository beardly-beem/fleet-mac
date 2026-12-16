import Carbon.HIToolbox
import FleetModel
import Foundation

/// A system-wide hotkey through Carbon's RegisterEventHotKey, which needs no permission.
@MainActor
final class GlobalHotkey {
    private static var onPress: (() -> Void)?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// The quick command key from the app's settings, or the default when it is unset or unreadable.
    static var quickCommand: Hotkey {
        AppSettings { UserDefaults.standard.object(forKey: $0) }.quickCommand
    }

    /// Returns the Carbon status, noErr on success.
    func register(_ key: Hotkey, onPress: @escaping () -> Void) -> OSStatus {
        Self.onPress = onPress
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotkey.onPress?() } }
            return noErr
        }, 1, &spec, nil, &handler)
        guard installed == noErr else { return installed }
        let id = EventHotKeyID(signature: OSType(0x4348_4C45), id: 1)  // "CHLE"
        return RegisterEventHotKey(key.keyCode, Self.carbonModifiers(key.modifiers), id, GetApplicationEventTarget(), 0, &hotKey)
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        Self.onPress = nil
    }

    /// The system shortcuts that are on in System Settings > Keyboard > Keyboard Shortcuts
    /// (Spotlight, Mission Control, input sources and the rest), as key code and modifiers.
    static func systemShortcuts() -> [(code: UInt32, modifiers: UInt32)] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let array = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return array.compactMap { entry in
            guard (entry[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = (entry[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value,
                  let mods = (entry[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value else { return nil }
            return (code, mods & UInt32(controlKey | optionKey | shiftKey | cmdKey))
        }
    }

    /// Why macOS would take this key before Chloe sees it, or nil.
    static func systemClash(_ key: Hotkey) -> String? {
        let mods = carbonModifiers(key.modifiers)
        return systemShortcuts().contains { $0.code == key.keyCode && $0.modifiers == mods }
            ? "\(key.display) is a macOS shortcut that is on in System Settings > Keyboard > Keyboard Shortcuts." : nil
    }

    static func carbonModifiers(_ modifiers: Hotkey.Modifiers) -> UInt32 {
        var flags = 0
        if modifiers.contains(.control) { flags |= controlKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        if modifiers.contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }
}
