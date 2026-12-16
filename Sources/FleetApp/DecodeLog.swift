import Foundation

/// Writes what the app could not read from the board to `decode-<time>.log` in the hang reports'
/// folder: once each time the set of problems changes, not on every fetch. Keeps the newest 20.
@MainActor
final class DecodeLog {
    private let folder: URL
    private let keep: Int
    private var last: [String] = []

    init(folder: URL, keep: Int = 20) {
        self.folder = folder
        self.keep = keep
    }

    /// The problems of the latest fetch. An empty list after problems is written too, as the fix.
    func note(_ problems: [String]) {
        guard problems != last else { return }
        last = problems
        let lines = problems.isEmpty ? ["Everything reads again."] : problems
        let text = (["Chloe \(Date().formatted(.iso8601))"] + lines).joined(separator: "\n") + "\n"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)).replacingOccurrences(of: ":", with: "")
            try Data(text.utf8).write(to: folder.appending(path: "decode-\(stamp).log"))
        } catch {
            print("could not write the decode log: \(error)")
        }
        prune()
    }

    private func prune() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let logs = files.filter { $0.lastPathComponent.hasPrefix("decode-") && $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in logs.dropFirst(keep) { try? FileManager.default.removeItem(at: old) }
    }
}
