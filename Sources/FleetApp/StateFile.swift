import Foundation

/// One Codable value saved as JSON in the app's Application Support folder.
struct StateFile<Value: Codable> {
    let url: URL

    static func named(_ name: String) -> StateFile {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return StateFile(url: base.appending(path: Bundle.main.bundleIdentifier ?? "Chloe").appending(path: name))
    }

    func load() -> Value? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    func save(_ value: Value) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            print("could not save \(url.lastPathComponent): \(error)")
        }
    }
}
