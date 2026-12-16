import FleetAPI
import FleetModel
import Foundation
import Sandbox

/// The store against a sandbox server: new cards arrive through the folder watcher, and the
/// feed keeps going across a server restart.
@MainActor
struct StoreCheck {
    func run(into report: inout CheckReport) async throws {
        let sandbox = try await Task.detached { try Sandbox.start() }.value
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: .sandbox(sandbox))
        let store = BoardStore()
        var announced: [BoardEvent] = []
        store.onUpdate = { announced += $0 }
        store.start(feed: BoardFeed(client: client, fleetRoot: sandbox.root))
        defer { store.stop() }
        try await waitUntil("first fetch") { store.board != nil }

        var times: [Duration] = []
        for i in 0..<10 {
            let id = "store-check-\(i)"
            let start = ContinuousClock.now
            try sandbox.dropCard(id: id, title: "Store check \(i)")
            try await waitUntil("card \(id) in the store", timeout: .seconds(5)) { store.board?.cards.contains { $0.id == id } == true }
            times.append(ContinuousClock.now - start)
        }
        let worst = times.max() ?? .zero
        report.expect(worst < .seconds(1), "new card reaches the store",
                      "10 cards, slowest \(ms(worst)), median \(ms(times.sorted()[times.count / 2])) (the page polls every 20 s)")
        let announcedCards = announced.filter { if case .newCard = $0 { true } else { false } }.count
        report.expect(announcedCards == 10, "diff lists each new card once", "\(announcedCards) new-card events for 10 cards")

        try await Task.detached { try sandbox.restart() }.value
        let start = ContinuousClock.now
        try sandbox.dropCard(id: "after-restart", title: "After restart")
        try await waitUntil("card after restart", timeout: .seconds(5)) { store.board?.cards.contains { $0.id == "after-restart" } == true }
        report.pass("feed survives a restart", "a card dropped after the restart reached the store in \(ms(ContinuousClock.now - start))")
    }

    private func ms(_ d: Duration) -> String {
        d.formatted(.units(allowed: [.milliseconds]))
    }
}
