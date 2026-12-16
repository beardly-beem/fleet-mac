import AppKit
import Foundation
import WebKit

/// Serves the web board to the app's parity checks, so the app itself has no web view.
/// `fleet-bench --page URL` loads the page off screen, then answers one JSON request per line
/// on standard input with one JSON line on standard output:
///
///   {"script": "...", "args": {...}}   runs the script as an async page function, answers {"result": "..."}
///   {"shot": "/path.png"}              saves a picture of the page, answers {"result": ""}
///   {"size": [390, 844]}               resizes the page, as a phone's screen, answers {"result": ""}
///
/// A failure answers {"error": "..."}. The process quits when standard input closes.
@MainActor
enum PageDriver {
    static func run(url: URL) async {
        let board = WebBoard(url: url)
        let ready = (try? await board.waitFor("typeof cards !== 'undefined' && Array.isArray(cards) && cards.length > 0")) != nil
        answer(ready ? ["result": "ready"] : ["error": "the page did not load"])
        let lines = AsyncStream<String> { continuation in
            Thread.detachNewThread {
                while let line = readLine() { continuation.yield(line) }
                continuation.finish()
            }
        }
        for await line in lines {
            guard let request = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                answer(["error": "not a JSON object"])
                continue
            }
            do {
                if let size = request["size"] as? [Double], size.count == 2 {
                    board.resize(to: NSSize(width: size[0], height: size[1]))
                    answer(["result": ""])
                } else if let path = request["shot"] as? String {
                    try await board.shot(to: URL(fileURLWithPath: path))
                    answer(["result": ""])
                } else {
                    let script = request["script"] as? String ?? ""
                    let args = (request["args"] as? [String: Any] ?? [:]).compactMapValues(sendable)
                    let value = try await board.call(script, args)
                    answer(["result": value as? String ?? ""])
                }
            } catch {
                answer(["error": "\(error)"])
            }
        }
        board.close()
    }

    private static func sendable(_ value: Any) -> (any Sendable)? {
        switch value {
        case let s as String: s
        case let n as NSNumber: n.doubleValue.rounded() == n.doubleValue ? n.intValue : n.doubleValue
        default: nil
        }
    }

    private static func answer(_ object: [String: String]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        FileHandle.standardOutput.write(data + Data("\n".utf8))
    }
}
