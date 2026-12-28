import AppKit
import FleetModel
import Foundation

/// No list row is drawn shorter than its content, so no card hides under the row or group header
/// below it. Works on the user's real board (GET /api/cards from `FLEET_LIVE_BOARD`, default the local
/// board), read at run time only, or the fixture board when that does not answer. In Everything it
/// moves the last card of each group to Other and back, moves a card from Other into the group and
/// back, then makes the window narrower and wider. `scripts/app-check.sh` launches it asking for
/// scroll bars always shown, as a Mac with a mouse plugged in does, and the app must still use
/// overlay bars.
@MainActor
struct ListClippingCheck {
    func run(into report: inout CheckReport) async throws {
        let (start, source) = await Self.startingBoard()
        let board = NativeBoard(placement: .offScreen, defaults: .scratch(), copy: { _ in }, openURL: { _ in })
        board.window.setContentSize(NSSize(width: 1280, height: 820))
        board.show()
        defer { board.window.orderOut(nil) }

        var snapshot = start
        board.apply(snapshot, chat: [])
        board.model.show(.everything)
        let open = board.model.lists?.everything ?? []
        guard open.contains(where: { $0.project != nil }), let other = open.last(where: { $0.project == nil })?.id else {
            report.expect(false, "\(source) has open cards in a project and in Other", "\(open.count) open cards")
            return
        }

        var results: [String] = []
        func look(_ step: String) async throws {
            let problems = try await Self.clippedRows(board)
            results.append(problems.isEmpty ? "\(step): ok" : "\(step): " + problems.joined(separator: ", "))
        }
        func move(_ id: String, to project: String?, _ step: String) async throws {
            guard let i = snapshot.cards.firstIndex(where: { $0.id == id }) else { return }
            snapshot.cards[i].project = try project.map { try JSONDecoder().decode(Project.self, from: Data(#"{"name": "\#($0)"}"#.utf8)) }
            board.apply(snapshot, chat: [])
            try await look(step)
        }

        // The last card of a group is the one the next group's header can cover.
        let lastInGroup = Dictionary(grouping: open.filter { $0.project != nil }) { $0.project!.name }.compactMapValues { $0.last?.id }
        for (name, id) in lastInGroup.sorted(by: { $0.key < $1.key }) {
            board.model.select(.card(id))
            try await look("\(name): selected")
            try await move(id, to: nil, "\(name): its last card moved to Other")
            try await move(id, to: name, "\(name): the card moved back")
            try await move(other, to: name, "\(name): a card from Other joined it")
            try await move(other, to: nil, "\(name): that card went back to Other")
        }
        for width in [1180, 1400, 1280] as [CGFloat] {
            board.window.setContentSize(NSSize(width: width, height: 820))
            try await look("window \(Int(width)) wide")
        }
        report.expect(results.allSatisfy { $0.hasSuffix(": ok") },
                      "on \(source), no row in Everything is shorter than its content as cards change group (\(results.count) steps)",
                      results.filter { !$0.hasSuffix(": ok") }.joined(separator: "; "))

        // The cause on Dec 8 was an always-shown scroll bar taking width from the rows after
        // they were measured. The app now keeps every scroll bar an overlay bar, also when the
        // Mac asks for always-shown ones, as this check's launch does.
        func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        let all = board.window.contentView.map(scrolls) ?? []
        let legacy = all.filter { $0.scrollerStyle != .overlay }
        report.expect(NSScroller.preferredScrollerStyle == .overlay && !all.isEmpty && legacy.isEmpty,
                      "every scroll bar is an overlay bar that takes no width, whatever the Mac's setting",
                      "\(all.count) scroll areas in the window, \(legacy.count) with an always-shown bar; the launch asked for "
                      + "\(ProcessInfo.processInfo.arguments.drop { $0 != "-AppleShowScrollBars" }.dropFirst().first ?? "nothing")")
    }

    /// The user's board when the local server answers, else the fixture board.
    static func startingBoard() async -> (BoardSnapshot, String) {
        let base = ProcessInfo.processInfo.environment["FLEET_LIVE_BOARD"] ?? "http://127.0.0.1:4317"
        if let url = URL(string: base + "/api/cards"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let live = try? JSONDecoder().decode(BoardSnapshot.self, from: data) {
            return (live, "the live board")
        }
        return (PartsSheet.board, "the fixture board")
    }

    /// The rows on screen whose row is shorter than the cell inside it: the cell's end is cut off,
    /// under the next row or group header.
    static func clippedRows(_ board: NativeBoard) async throws -> [String] {
        for _ in 0..<8 {
            (board.window.contentView?.superview ?? board.window.contentView)?.layoutSubtreeIfNeeded()
            board.window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        // The table's rows: each group's header, then its rows.
        let names = board.model.sections.flatMap { s in [s.title].compactMap { $0 } + s.rows.map { $0.selection.map { "\($0)" } ?? "a row" } }
        guard let table = tables(in: board.window.contentView?.superview).first(where: { $0.numberOfRows == names.count }) else {
            return ["no list with the \(names.count) rows of \(board.model.view)"]
        }
        var found: [String] = []
        for r in 0..<table.numberOfRows {
            guard let row = table.rowView(atRow: r, makeIfNecessary: false),
                  let cell = table.view(atColumn: 0, row: r, makeIfNecessary: false) else { continue }
            if cell.frame.height - row.frame.height > 1 {
                found.append("\(names[r]) is \(Int(row.frame.height)) pt tall, its content \(Int(cell.frame.height)) pt")
            }
        }
        return found
    }

    static func tables(in view: NSView?) -> [NSTableView] {
        guard let view else { return [] }
        return (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
    }
}
