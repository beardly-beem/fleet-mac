import AppKit
import FleetModel

/// Plays a notification sound from Settings, as the notification would.
@MainActor
enum ChimePlayer {
    /// The chime's file in the app's resources. Nil for the Mac's own sound, or outside the app.
    static func url(_ sound: NoticeSound, bundle: Bundle = .main) -> URL? {
        guard let name = sound.fileName else { return nil }
        let file = name as NSString
        return bundle.url(forResource: file.deletingPathExtension, withExtension: file.pathExtension)
    }

    static func play(_ sound: NoticeSound) {
        if sound == .system {
            SoundLog.shared.beep("Settings played the macOS default sound as a preview")
            NSSound.beep()
            return
        }
        // A chime missing from the app plays nothing, never the error sound in its place.
        guard let url = url(sound), let chime = NSSound(contentsOf: url, byReference: true) else { return }
        chime.play()
    }
}
