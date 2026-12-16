import AppKit
import FleetAPI
import FleetModel
import Foundation

/// What the main thread does after each fetch, timed at a realistic size: 150 cards (10 of them
/// meeting preps) and 1,000 chat messages, with the app's full wiring. Every step stays well
/// under a frame budget, so none of them can freeze the window.
@MainActor
struct MainThreadCostCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let file = StateFile<Attention.Saved>(url: rig.sandbox.root.appending(path: "cost-attention.json"))
        let attention = Attention(store: rig.store, notifier: Notifier(deliver: { _ in }), file: file)
        Wiring.connectNative(rig.native, board: { rig.sandbox.url }, store: rig.store, attention: attention)
        let model = rig.model
        let today = MeetingAlerts.day(.now)
        for i in 0..<150 {
            var extra: [String: Any] = ["found": ChoiceHangCheck.longFound, "choices": ["Yes", "No"], "effort": i % 2 == 0 ? "quick" : "focus"]
            if i < 10 { extra["meeting_start"] = Date().addingTimeInterval(Double(i + 1) * 1800).formatted(.iso8601) }
            try rig.sandbox.dropCard(id: i < 10 ? "prep-\(today)-cost\(i)" : "cost-\(i)", title: "Cost card \(i)", extra: extra)
        }
        let start = Date().addingTimeInterval(-86_400)
        for i in 0..<1000 {
            try rig.sandbox.appendChat(ChatScrollCheck.message(i, at: start.addingTimeInterval(Double(i) * 60)))
        }
        await rig.feed.refresh()
        try await waitUntil("150 cards and 1,000 messages", timeout: .seconds(20)) {
            (model.lists?.board.cards.count ?? 0) >= 150 && model.chat.last?.id == "c-999"
        }
        // One fetch, as the feed delivers it, timed through the store on the main thread.
        let client = BoardClient(endpoint: .sandbox(rig.sandbox))
        let update = BoardFeed.Update.board(try await client.snapshot(), try await client.chat(), nil)
        guard case .board(let board, let chat, _) = update else { return }
        model.select(.card("cost-20"))
        rig.render()

        var steps: [(String, Duration)] = []
        func time(_ name: String, _ work: () -> Void) {
            var best = Duration.seconds(60)
            for _ in 0..<3 {
                let t = ContinuousClock.now
                work()
                best = min(best, ContinuousClock.now - t)
            }
            steps.append((name, best))
        }
        time("a fetch through the store (model, attention, bell, meeting alerts, save)") { rig.store.apply(update) }
        time("redraw after a fetch") { model.apply(board: board, chat: chat.messages, projects: nil); rig.render() }
        time("bell list") { _ = attention.needsYou() }
        time("meeting alerts") { _ = MeetingAlerts.upcoming(board: board, now: .now) }
        time("chat merge") { _ = ChatHistory.merge(model.chat, chat.messages) }
        time("attention save") { file.save(Attention.Saved(diff: rig.store.diff, unseen: attention.unseen)) }
        let sounds = rig.sandbox.root.appending(path: "Sounds-\(UUID().uuidString)")
        time("chime copy, first use") { _ = ChimeLibrary(folder: sounds.appending(path: UUID().uuidString)).name(for: .coin) }
        time("select the next card") { _ = model.perform(.nextItem); rig.render() }
        time("open the chat") { model.select(.chat); rig.render(); model.select(.card("cost-20")); rig.render() }

        steps.append(("(sizes: \(board.cards.count) cards, \(chat.messages.count) messages served, \(model.chat.count) held)", .zero))
        let budget = Duration.milliseconds(150)
        let slow = steps.filter { $0.1 > budget }
        report.expect(slow.isEmpty, "every main-thread step after a fetch stays under 150 ms at 150 cards and 1,000 messages",
                      steps.map { "\($0.0) \(Self.ms($0.1))" }.joined(separator: "; "))
    }

    static func ms(_ d: Duration) -> String {
        String(format: "%.1f ms", Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000)
    }
}
