import Foundation

/// A sandbox copy of the board server, started through bench/sandbox.py. It lives as long as
/// this process holds the pipe to its stdin. Never the live board: the script picks a spare port.
public final class Sandbox: @unchecked Sendable {
    public let url: URL
    public let cardsFolder: URL
    /// A fleet-shaped folder: `out/cards`, `out/board`, `state`.
    public let root: URL
    /// Where the sandbox server leaves its write key.
    public var tokenFile: URL { root.appending(path: "state/board-token") }
    private let process: Process
    private let input: Pipe
    private let output: FileHandle
    private let lock = NSLock()

    /// The repo this file lives in, for callers that do not pass one.
    public static let defaultRepo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The server copy gets the signed approvals patch, then `patches` (file names in patches/).
    /// `config` adds keys to its config, for example `board_approval_key` to pin a test key.
    public static func start(repo: URL = defaultRepo, benchJS: URL? = nil, patches: [String] = [],
                             config: [String: any Sendable] = [:]) throws -> Sandbox {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        let configJSON = String(decoding: try JSONSerialization.data(withJSONObject: config), as: UTF8.self)
        var arguments = ["-B", repo.appending(path: "bench/sandbox.py").path,
                         "--server-patch", repo.appending(path: "patches/board-server-touchid.patch").path]
        for patch in patches { arguments += ["--server-patch", repo.appending(path: "patches/\(patch)").path] }
        arguments += ["--config", configJSON, "serve"]
        if let benchJS { arguments += ["--bench-js", benchJS.path] }
        process.arguments = arguments
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        let line = try readLine(output.fileHandleForReading)
        struct Ready: Decodable { let url: String, root: String, cards: String }
        let ready = try JSONDecoder().decode(Ready.self, from: Data(line.utf8))
        return Sandbox(url: URL(string: ready.url)!, cardsFolder: URL(fileURLWithPath: ready.cards),
                       root: URL(fileURLWithPath: ready.root), process: process, input: input,
                       output: output.fileHandleForReading)
    }

    private init(url: URL, cardsFolder: URL, root: URL, process: Process, input: Pipe, output: FileHandle) {
        self.url = url
        self.cardsFolder = cardsFolder
        self.root = root
        self.process = process
        self.input = input
        self.output = output
    }

    /// Closing stdin makes the sandbox stop its server and delete its folder.
    public func stop() {
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
    }

    /// Restarts the server on the same port and folder. It comes back with a new token.
    /// Blocks until the new server answers.
    public func restart() throws {
        try lock.withLock {
            try input.fileHandleForWriting.write(contentsOf: Data("restart\n".utf8))
            guard try Self.readLine(output) == "restarted" else { throw SandboxError.didNotRestart }
        }
    }

    /// Stops the server and keeps its folder, so the board is unreachable until `up()`.
    public func down() throws { try command("down") }

    /// Starts the server again after `down()`. Blocks until it answers.
    public func up() throws { try command("up") }

    private func command(_ word: String) throws {
        try lock.withLock {
            try input.fileHandleForWriting.write(contentsOf: Data("\(word)\n".utf8))
            guard try Self.readLine(output) == word else { throw SandboxError.didNotRestart }
        }
    }

    /// Writes a card next to the cards folder, then renames it in, so the server never sees half a file.
    @discardableResult
    public func dropCard(id: String, title: String, extra: [String: Any] = [:]) throws -> Date {
        var card: [String: Any] = [
            "title": title, "source": "other", "effort": "quick", "background": "Sandbox card.",
            "found": "Sandbox card.", "recommendation": "Sandbox card.",
        ]
        card.merge(extra) { $1 }
        let staging = root.appending(path: "\(id).json.tmp")
        try JSONSerialization.data(withJSONObject: card).write(to: staging)
        let target = cardsFolder.appending(path: "\(id).json")
        let start = Date()
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: staging)
        } else {
            try FileManager.default.moveItem(at: staging, to: target)
        }
        return start
    }

    public func removeCard(id: String) throws {
        try FileManager.default.removeItem(at: cardsFolder.appending(path: "\(id).json"))
    }

    /// Appends one line to the sandbox chat log, as the agent's reply script would.
    public func appendChat(_ message: [String: Any]) throws {
        let log = root.appending(path: "out/board/chat.jsonl")
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    }

    private static func readLine(_ handle: FileHandle) throws -> String {
        var bytes = Data()
        while true {
            let next = try handle.read(upToCount: 1) ?? Data()
            if next.isEmpty || next == Data("\n".utf8) { break }
            bytes.append(next)
        }
        guard !bytes.isEmpty else { throw SandboxError.didNotStart }
        return String(decoding: bytes, as: UTF8.self)
    }
}

public enum SandboxError: Error {
    case didNotStart
    case didNotRestart
}
