import AppKit
import FleetModel
import Foundation

/// Malformed records on a sandbox board: a card with no title, a Quest log item with a number
/// for its title, a waiting item with no person (the shape that took the user's board down on
/// 2026-12-08) and a chat message with no time. Each is left out with its reason in the banner,
/// everything else loads, the status stays Live, and the reasons go to the decode log. A Quest
/// log the app cannot read at all shows that reason in the status, never "unreachable".
@MainActor
struct BadRecordsCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        let goodCards = try need(rig.store.board?.cards.count, "the first board")
        let attackFile = rig.sandbox.root.appending(path: "out/board/attack.json")
        let attack = try JSONSerialization.jsonObject(with: Data(contentsOf: attackFile)) as? [String: Any] ?? [:]
        let goodItems = (attack["items"] as? [Any])?.count ?? 0, goodWaiting = (attack["waiting"] as? [Any])?.count ?? 0
        let log = DecodeLog(folder: rig.sandbox.root.appending(path: "hangs"))
        let fetched = rig.store.onFetch
        rig.store.onFetch = { update in
            fetched(update)
            switch update {
            case .board(let b, let chat, _): log.note(b.skipped + chat.skipped)
            case .unreadable(let reason): log.note([reason])
            case .unreachable: break
            }
        }

        var bad = attack
        bad["items"] = ((attack["items"] as? [Any]) ?? []) + [["card": "fx-big-brief", "title": 8]]
        bad["waiting"] = ((attack["waiting"] as? [Any]) ?? []) + [["who": "Robin", "what": "Signed order form", "context": "Asked Friday.",
                                                                    "url": "https://example.com/thread", "card": "fx-big-brief"]]
        try JSONSerialization.data(withJSONObject: bad).write(to: attackFile)
        try rig.sandbox.dropCard(id: "bad-no-title", title: "x", extra: ["title": NSNull()])
        try rig.sandbox.appendChat(["id": "bad-chat", "from": "chloe", "text": "No time on this one."])
        await rig.feed.refresh()
        try await waitUntil("the bad records read") { model.skipped.count >= 4 }
        rig.render()
        let board = try need(rig.store.board, "the board")
        let want = ["Couldn't read card", "Couldn't read Quest log item \(goodItems + 1) (fx-big-brief): title has the wrong type",
                    "Couldn't read waiting item \(goodWaiting + 1) (Robin): missing person", "Couldn't read chat message"]
        let reasons = model.skipped
        report.expect(model.connection == .live && board.cards.count == goodCards && board.attack?.items?.count == goodItems
                      && board.attack?.waiting?.count == goodWaiting && model.lists != nil
                      && zip(want, reasons.sorted { a, b in (want.firstIndex { a.hasPrefix($0) } ?? 9) < (want.firstIndex { b.hasPrefix($0) } ?? 9) })
                          .allSatisfy { $1.hasPrefix($0) },
                      "one bad record of each kind leaves the rest loaded",
                      "status \(model.connection.text), \(board.cards.count) cards, \(board.attack?.items?.count ?? 0) Quest log items, \(board.attack?.waiting?.count ?? 0) waiting items; left out: \(reasons.joined(separator: " | "))")
        let banner = BoardStatus.skippedBanner(reasons) ?? ""
        report.expect(banner.hasPrefix(reasons[0]) && banner.hasSuffix("(and \(reasons.count - 1) more). The rest of the board loaded."),
                      "the banner names the first reason", banner)

        let logs = ((try? FileManager.default.contentsOfDirectory(at: rig.sandbox.root.appending(path: "hangs"), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("decode-") }
        let written = logs.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
        for _ in 0..<2 { await rig.feed.refresh() }
        let again = ((try? FileManager.default.contentsOfDirectory(at: rig.sandbox.root.appending(path: "hangs"), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("decode-") }.count
        report.expect(logs.count == 1 && reasons.allSatisfy(written.contains) && again == 1,
                      "the reasons go to the decode log once", "\(logs.count) log written with all \(reasons.count) reasons, \(again) after two more fetches")

        bad["items"] = "not a list"
        try JSONSerialization.data(withJSONObject: bad).write(to: attackFile)
        await rig.feed.refresh()
        try await waitUntil("unreadable") { if case .unreadable = model.connection { true } else { false } }
        report.expect(model.connection.text == "Couldn't read the board: attack.items has the wrong type" && model.lists?.board.cards.count == goodCards,
                      "a board the app cannot read says why, not unreachable", "status \"\(model.connection.text)\", the last board stays on screen")

        try JSONSerialization.data(withJSONObject: attack).write(to: attackFile)
        try rig.sandbox.removeCard(id: "bad-no-title")
        await rig.feed.refresh()
        try await waitUntil("live again") { model.connection == .live && model.skipped.count == 1 }
        report.pass("fixed records come back", "Live again; only the chat message, still in the log, is left out: \(model.skipped)")
    }
}
