import Foundation

/// How a trial run is driven.
enum TrialMode: String, Codable, Sendable {
    /// No prompts: reads permission state, creates or reloads the key, registers the hotkey.
    case quiet
    /// The user's first run: asks for notifications, signs with Touch ID, waits for the hotkey.
    case first
    /// The run after a rebuild: permission and key must still be there, one Touch ID.
    case rebuild

    init?(arguments: [String]) {
        guard let i = arguments.firstIndex(of: "--trial") else { return nil }
        self = arguments.indices.contains(i + 1) ? TrialMode(rawValue: arguments[i + 1]) ?? .quiet : .quiet
    }
}

struct TrialCheck: Codable, Sendable {
    enum Result: String, Codable, Sendable { case pass, fail, skipped }
    var name: String
    var result: Result
    var detail: String
}

struct TrialReport: Codable, Sendable {
    var mode: TrialMode
    var build: String
    var at: Date
    var checks: [TrialCheck]

    /// Saves the report under Application Support, as `<time>-<mode>.json` and `latest.json`.
    func save() throws -> URL {
        let folder = TrialFiles.folder
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        let stamp = ISO8601DateFormatter().string(from: at).replacingOccurrences(of: ":", with: "")
        try data.write(to: folder.appending(path: "\(stamp)-\(mode.rawValue).json"))
        let latest = folder.appending(path: "latest.json")
        try data.write(to: latest)
        return latest
    }
}

enum TrialFiles {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appending(path: Bundle.main.bundleIdentifier ?? "Fleet").appending(path: "trial")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
