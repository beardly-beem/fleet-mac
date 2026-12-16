import CryptoKit
import FleetModel
import Foundation

/// Puts the chimes where Notification Center finds named sounds, and gives the name to request.
///
/// Notification Center does not find a named sound inside this app's bundle: it plays its fallback
/// tone instead, and keeps playing the fallback for that name while it runs, even after a file with
/// that name appears. It does find sounds in ~/Library/Sounds. So each chime is copied there under a
/// name made from its content, which the system has never failed to find.
@MainActor
final class ChimeLibrary {
    static let user = ChimeLibrary(folder: URL.libraryDirectory.appending(path: "Sounds"))

    private let folder: URL
    private let bundle: Bundle
    private var names: [NoticeSound: String] = [:]

    init(folder: URL, bundle: Bundle = .main) {
        self.folder = folder
        self.bundle = bundle
    }

    /// The name for the notification request, once the chime is in the folder.
    /// Nil plays the Mac's own sound: the system sound was picked, or the chime could not be copied.
    func name(for sound: NoticeSound) -> String? {
        if let name = names[sound] { return name }
        guard let source = ChimePlayer.url(sound, bundle: bundle), let data = try? Data(contentsOf: source) else { return nil }
        let digest = SHA256.hash(data: data).prefix(4).map { String(format: "%02x", $0) }.joined()
        guard let name = sound.installedName(digest: digest) else { return nil }
        let target = folder.appending(path: name)
        if !FileManager.default.fileExists(atPath: target.path) {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: target, options: .atomic)
            } catch {
                print("could not copy the \(sound.rawValue) chime to \(folder.path): \(error)")
                return nil
            }
        }
        names[sound] = name
        return name
    }
}
