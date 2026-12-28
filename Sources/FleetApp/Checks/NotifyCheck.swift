import FleetAPI
import FleetModel
import Foundation
import Sandbox
import UserNotifications

/// Notifications against a sandbox server, with a recorder in place of the system: each of the
/// five kinds fires once, each card notice names its card, snoozed and closed cards stay quiet, a relaunch repeats nothing, and
/// each notice opens the right place in the window.
@MainActor
struct NotifyCheck {
    func run(into report: inout CheckReport) async throws {
        let sandbox = try await Task.detached { try Sandbox.start() }.value
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: .sandbox(sandbox))
        let file = StateFile<Attention.Saved>(url: sandbox.root.appending(path: "app-attention.json"))

        let log = PostedLog()
        let (store, feed, attention) = try await launch(client: client, sandbox: sandbox, file: file) { log.posted.append((.now, $0)) }
        report.expect(log.posted.isEmpty, "first look is quiet", "\(log.posted.count) notices for what was already on the board")

        // Snoozed and closed before they arrive, each with a reply from the agent.
        try setBoardState(sandbox, ["nt-snoozed": ["status": "open", "snooze_until": "2099-01-01T00:00:00Z"],
                                    "nt-closed": ["status": "done", "closed_at": isoNow()]])
        let reply: [String: Any] = ["thread": [["at": isoNow(), "text": "Reply on a quiet card"]]]
        try sandbox.dropCard(id: "nt-snoozed", title: "Snoozed card", extra: reply)
        try sandbox.dropCard(id: "nt-closed", title: "Closed card", extra: reply)

        var latency: [String: Duration] = [:]
        func expectNotice(_ kind: String, key: String, _ trigger: () async throws -> Void) async throws {
            let start = ContinuousClock.now
            try await trigger()
            try await waitUntil("\(kind) notice") { log.first(key) != nil }
            latency[kind] = log.first(key)!.at - start
        }
        try await expectNotice("new card", key: "card|nt-new") {
            try sandbox.dropCard(id: "nt-new", title: "A new card")
        }
        try await expectNotice("\(AgentName.current) chat reply", key: "chat|nt-chat") {
            try sandbox.appendChat(["id": "nt-chat", "at": isoNow(), "from": "chloe", "text": "Here is the answer", "files": []])
        }
        let replyAt = isoNow()
        try await expectNotice("\(AgentName.current) card reply", key: "reply|nt-new|\(replyAt)") {
            try sandbox.dropCard(id: "nt-new", title: "A new card", extra: ["thread": [["at": replyAt, "text": "Updated the draft"]]])
        }
        // The sandbox server refuses this fixture's repo, so the send fails with a new attempt.
        try await expectNotice("failed send", key: "failed|fx-github-multi|1|") {
            _ = try await client.post("/api/cards/fx-github-multi/send", json: JSONSerialization.data(withJSONObject: ["index": 1]))
        }
        try await expectNotice("watcher stale", key: "stale|2026-01-01T00:00:00Z") {
            try Data(#"{"last_run": "2026-01-01T00:00:00Z"}"#.utf8).write(to: sandbox.root.appending(path: "state/watcher.json"))
            await feed.refresh()  // the watcher file is not watched, the 20 second poll would pick it up
        }
        for (kind, time) in latency.sorted(by: { $0.key < $1.key }) {
            report.expect(time < .seconds(2), "\(kind) notifies", "posted \(ms(time)) after the change")
        }

        // Every notice about a card names it: its title in the title, its id in the body.
        let unnamed = log.posted.map(\.request).filter { request in
            guard case .card(let id) = Notifier.target(from: request.content.userInfo) else { return false }
            let title = store.board?.cards.first { $0.id == id }?.title ?? id
            return !(request.content.title.contains(title) && request.content.body.hasPrefix("Card \(id)"))
        }
        let named = log.posted.filter { if case .card = Notifier.target(from: $0.request.content.userInfo) { true } else { false } }.count
        report.expect(named == 3 && unnamed.isEmpty, "each card notice names its card",
                      unnamed.isEmpty ? "\(named) card notices, e.g. \"\(log.first("card|nt-new")?.request.content.title ?? "")\" / \"\(log.first("card|nt-new")?.request.content.body ?? "")\""
                                      : "unnamed: \(unnamed.map { "\($0.content.title) / \($0.content.body)" })")

        for _ in 0..<3 { await feed.refresh(); try await Task.sleep(for: .milliseconds(300)) }
        let keys = log.posted.map(\.request.identifier)
        report.expect(keys.count == 5 && Set(keys).count == 5, "each fires once", "\(keys.count) notices after three more fetches: \(keys)")
        let quiet = keys.filter { $0.contains("nt-snoozed") || $0.contains("nt-closed") }
        let statuses = ["nt-snoozed", "nt-closed"].map { id in store.board?.cards.first { $0.id == id }?.status.rawValue ?? "missing" }
        report.expect(quiet.isEmpty && statuses == ["snoozed", "done"], "snoozed and closed cards stay quiet",
                      "both on the board as \(statuses), each with a reply from \(AgentName.midSentence), \(quiet.count) notices for them")

        // What the user is reading as it lands posts nothing: a chat reply with the chat in front, a
        // card reply with that card open. A reply on another card still posts, and both count as seen.
        let before = log.posted.count
        attention.inFront = { .chat }
        attention.showing = { .chat }
        try sandbox.appendChat(["id": "nt-read", "at": isoNow(), "from": "chloe", "text": "You are reading this", "files": []])
        let elsewhereAt = isoNow()
        try sandbox.dropCard(id: "nt-new", title: "A new card", extra: ["thread": [["at": elsewhereAt, "text": "A reply on a card not in front"]]])
        try await waitUntil("the card reply elsewhere") { log.first("reply|nt-new|\(elsewhereAt)") != nil }
        try await Task.sleep(for: .milliseconds(500))
        attention.inFront = { .card("nt-new") }
        attention.showing = { .card("nt-new") }
        let readAt = isoNow()
        try sandbox.dropCard(id: "nt-new", title: "A new card", extra: ["thread": [["at": elsewhereAt, "text": "A reply on a card not in front"],
                                                                                 ["at": readAt, "text": "A reply on the open card"]]])
        try await waitUntil("the open card's reply") { store.board?.cards.first { $0.id == "nt-new" }?.thread?.count == 2 }
        await feed.refresh()
        try await Task.sleep(for: .milliseconds(500))
        let posted = log.posted.dropFirst(before).map(\.request.identifier)
        let stillUnseen = attention.needsYou().filter { $0.target == .chat || ($0.target == .card("nt-new") && $0.kind.contains("replied")) }
        report.expect(posted == ["reply|nt-new|\(elsewhereAt)"] && stillUnseen.isEmpty, "a reply the user is reading posts nothing",
                      "with the chat in front its reply posted nothing, a reply on another card posted, with that card open its reply posted nothing; posted \(posted), \(stillUnseen.count) of them left unseen")
        attention.inFront = { nil }
        attention.showing = { nil }

        store.stop()
        withExtendedLifetime(attention) {}

        let afterRelaunch = PostedLog()
        let (relaunched, _, kept) = try await launch(client: client, sandbox: sandbox, file: file) { afterRelaunch.posted.append((.now, $0)) }
        try await Task.sleep(for: .milliseconds(500))
        relaunched.stop()
        withExtendedLifetime(kept) {}
        report.expect(afterRelaunch.posted.isEmpty, "no repeats on relaunch", "\(afterRelaunch.posted.count) notices after a relaunch with the saved state")

        // A click goes the way the app sends it: to the native board.
        let native = NativeBoard(placement: .offScreen, defaults: .scratch())
        defer { native.window.orderOut(nil) }
        let boardStore = BoardStore()
        Wiring.connectNative(native, board: { sandbox.url }, store: boardStore, attention: attention)
        boardStore.start(feed: BoardFeed(client: client, fleetRoot: sandbox.root))
        defer { boardStore.stop() }
        try await waitUntil("the native board") { native.model.lists != nil }
        for (_, request) in log.posted {
            let target = Notifier.target(from: request.content.userInfo)
            native.open(target)
            let expected: Selection? = switch target {
            case .card(let id): .card(id)
            case .chat: .chat
            case nil: nil
            }
            if let expected {
                report.expect(native.model.selection == expected, "click opens \(request.identifier)",
                              "the native board shows \(native.model.selection.map { "\($0)" } ?? "nothing")")
            } else {
                report.pass("click opens \(request.identifier)", "no card or chat to open, the board comes forward")
            }
        }
    }

    private func launch(client: BoardClient, sandbox: Sandbox, file: StateFile<Attention.Saved>,
                        record: @escaping (UNNotificationRequest) -> Void) async throws -> (BoardStore, BoardFeed, Attention) {
        let store = BoardStore(diff: Attention.savedDiff(file))
        let attention = Attention(store: store, notifier: Notifier(deliver: record), file: file)
        let feed = BoardFeed(client: client, fleetRoot: sandbox.root)
        store.start(feed: feed)
        try await waitUntil("first fetch") { store.board != nil }
        return (store, feed, attention)
    }

    private func setBoardState(_ sandbox: Sandbox, _ entries: [String: [String: Any]]) throws {
        let url = sandbox.root.appending(path: "state/board.json")
        var state = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
        var cards = state["cards"] as? [String: Any] ?? [:]
        for (id, entry) in entries { cards[id] = entry.merging(["log": []]) { a, _ in a } }
        state["cards"] = cards
        try JSONSerialization.data(withJSONObject: state).write(to: url)
    }

    private func isoNow() -> String {
        Date().formatted(.iso8601)
    }

    private func ms(_ d: Duration) -> String {
        d.formatted(.units(allowed: [.milliseconds]))
    }
}

/// What the recorder in place of the system received, in order.
@MainActor
private final class PostedLog {
    var posted: [(at: ContinuousClock.Instant, request: UNNotificationRequest)] = []

    func first(_ keyPrefix: String) -> (at: ContinuousClock.Instant, request: UNNotificationRequest)? {
        posted.first { $0.request.identifier.hasPrefix(keyPrefix) }
    }
}
