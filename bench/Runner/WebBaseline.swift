import Foundation
import Sandbox

/// The four web board measurements, each against the same sandbox.
@MainActor
struct WebBaseline {
    let options: Options

    func run() async throws -> BenchResults {
        let sandbox = try Sandbox.start(repo: options.repo, benchJS: options.repo.appending(path: "bench/measure.js"))
        defer { sandbox.stop() }
        var samples: [Metric: [Double]] = [:]

        samples[.coldLoad] = try await coldLoads(sandbox)
        let board = WebBoard(url: sandbox.url)
        defer { board.close() }
        _ = try await board.waitForNumber("h.firstList")
        _ = try await board.call("await __bench.showEverything()")
        let visibility = try await board.call("return __bench.visibility()") as? String ?? "unknown"
        samples[.openCard] = try await openCards(board)
        samples[.sendRoundTrip] = try await sends(board)
        samples[.newCardShows] = try await newCards(board, sandbox)
        return BenchResults(samples: samples, visibility: visibility, options: options)
    }

    /// From asking a fresh web view to load until the first card row is in the list.
    private func coldLoads(_ sandbox: Sandbox) async throws -> [Double] {
        var out: [Double] = []
        for _ in 0..<options.coldRuns {
            let start = Date()
            let board = WebBoard(url: sandbox.url)
            let first = try await board.waitForNumber("h.firstList")
            out.append(first - start.timeIntervalSince1970 * 1000)
            board.close()
        }
        return out
    }

    /// Opening the large card (tables and code), after opening a small one so the click is a real change.
    private func openCards(_ board: WebBoard) async throws -> [Double] {
        var out: [Double] = []
        for _ in 0..<options.runs {
            _ = try await board.number("return await __bench.openCard('fx-slack-thread')")
            out.append(try await board.number("return await __bench.openCard('fx-big-brief')"))
        }
        return out
    }

    /// From the confirming click to the Sent chip, through the fake 50 ms connector.
    private func sends(_ board: WebBoard) async throws -> [Double] {
        var out: [Double] = []
        for _ in 0..<options.runs {
            out.append(try await board.number("return await __bench.sendRoundTrip('fx-bench-send')"))
            _ = try await board.call("await __bench.reopen('fx-bench-send')")
        }
        return out
    }

    /// From renaming a card file into the cards folder to its row in the list.
    private func newCards(_ board: WebBoard, _ sandbox: Sandbox) async throws -> [Double] {
        var out: [Double] = []
        for i in 0..<options.runs {
            let id = "bench-new-\(i)"
            _ = try await board.call("__bench.arm(id)", ["id": id])
            let dropped = try sandbox.dropCard(id: id, title: "Benchmark new card \(i)")
            let seen = try await board.waitForNumber("h.seen[\"\(id)\"]", timeout: .seconds(90))
            out.append(seen - dropped.timeIntervalSince1970 * 1000)
            try sandbox.removeCard(id: id)
            // The row appears just after a poll. Waiting a random part of the 20 s poll interval
            // makes the next drop land at a uniform point in the cycle, so the samples are fair.
            try await Task.sleep(for: .milliseconds(Int.random(in: 0..<20_000)))
        }
        return out
    }
}
