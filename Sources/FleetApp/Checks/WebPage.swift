import Foundation
import Sandbox

/// The web board beside the native one, for the parity checks. It runs in `fleet-bench --page`
/// (bench/Runner/PageDriver.swift), so the app has no web view of its own. `scripts/app-check.sh`
/// builds that binary and names it in CHLOE_PAGE_DRIVER.
@MainActor
final class WebPage {
    private let process = Process()
    private let input = Pipe()
    /// Answer lines from the driver, oldest first, not yet read.
    private var answers: [String] = []

    init(url: URL) async throws {
        let driver = ProcessInfo.processInfo.environment["CHLOE_PAGE_DRIVER"]
            .map { URL(fileURLWithPath: $0) } ?? Sandbox.defaultRepo.appending(path: ".build/release/fleet-bench")
        guard FileManager.default.isExecutableFile(atPath: driver.path) else {
            throw CheckError.timedOut("no page driver at \(driver.path). Run the check through scripts/app-check.sh")
        }
        let output = Pipe()
        process.executableURL = driver
        process.arguments = ["--page", url.absoluteString]
        process.standardInput = input
        process.standardOutput = output
        let reader = output.fileHandleForReading
        try process.run()
        Task.detached { [weak self] in
            do { for try await line in reader.bytes.lines { await self?.received(line) } } catch {}
        }
        _ = try await next()
    }

    /// Runs `script` as an async function on the page and returns the string it returns.
    func run(_ script: String, _ arguments: [String: any Sendable] = [:]) async throws -> String {
        try await send(["script": script, "args": arguments])
    }

    /// Saves a picture of the page as PNG.
    func shot(to url: URL) async throws {
        _ = try await send(["shot": url.path])
    }

    /// Resizes the page, for example to a phone's screen.
    func resize(width: Double, height: Double) async throws {
        _ = try await send(["size": [width, height]])
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    private func send(_ request: [String: Any]) async throws -> String {
        let data = try JSONSerialization.data(withJSONObject: request)
        try input.fileHandleForWriting.write(contentsOf: data + Data("\n".utf8))
        return try await next()
    }

    private func received(_ line: String) { answers.append(line) }

    private func next() async throws -> String {
        try await waitUntil("the page driver's answer", timeout: .seconds(60)) { !answers.isEmpty || !process.isRunning }
        guard !answers.isEmpty, let answer = try? JSONSerialization.jsonObject(with: Data(answers.removeFirst().utf8)) as? [String: String] else {
            throw CheckError.timedOut("the page driver stopped")
        }
        if let error = answer["error"] { throw CheckError.timedOut("page: \(error)") }
        return answer["result"] ?? ""
    }
}
