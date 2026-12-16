import Foundation
import Testing
@testable import FleetModel

struct BoardRulesTests {
    let now = try! Date("2026-12-07T19:00:00Z", strategy: .iso8601)

    @Test func theBannerShowsPastFifteenMinutesAndWhenTheWatcherNeverRan() {
        #expect(BoardStatus.banner(watcherLastRun: "2026-12-07T18:46:00Z", now: now) == nil)
        #expect(BoardStatus.banner(watcherLastRun: "2026-12-07T18:44:00Z", now: now)?.hasPrefix("The watcher last ran 16 minutes ago.") == true)
        #expect(BoardStatus.banner(watcherLastRun: nil, now: now)?.hasPrefix("The watcher has not reported a run yet.") == true)
    }

    @Test func theRingTurnsOrangeAt70AndRedAt90AndFadesAfter6Hours() throws {
        func ring(_ pct: Double, at: String = "2026-12-07T18:00:00Z") throws -> UsageRing? {
            let json = #"{"at": "\#(at)", "seven_day": {"used_percentage": \#(pct), "resets_at": 1796673600}}"#
            return UsageRing(try JSONDecoder().decode(ClaudeUsage.self, from: Data(json.utf8)), now: now)
        }
        #expect(try ring(69.9)?.tone == .normal)
        #expect(try ring(70)?.tone == .warn)
        #expect(try ring(90)?.tone == .high)
        #expect(try ring(72)?.stale == false)
        #expect(try ring(72, at: "2026-12-07T12:00:00Z")?.stale == true)
        #expect(try ring(72)?.tooltip.hasPrefix("Claude plan usage\n7-day: 72% used, resets ") == true)
        #expect(UsageRing(nil, now: now) == nil)
    }

    @Test func aNoteFromTodayShowsOnlyItsTime() {
        let denver = TimeZone(identifier: "America/Denver")!
        #expect(TimeText.note("2026-12-07T18:04:00Z", now: now, zone: denver) == "11:04 AM")
        #expect(TimeText.note("2026-12-06T22:48:00Z", now: now, zone: denver) == "Dec 6, 3:48 PM")
        // 05:30Z on Dec 7 is still Dec 6 in Denver.
        #expect(TimeText.note("2026-12-07T05:30:00Z", now: now, zone: denver) == "Dec 6, 10:30 PM")
    }

    @Test func greetingByTimeOfDay() {
        #expect([8, 13, 19].map(BoardStatus.greeting) == ["Morning, Kade.", "Afternoon, Kade.", "Evening, Kade."])
    }

    @Test func numberKeysSwitchViewsOnlyWhenNotTyping() {
        #expect(Shortcuts.command(for: .character("3"), modifiers: [], typing: false) == .show(.focus))
        #expect(Shortcuts.command(for: .character("3"), modifiers: [], typing: true) == nil)
        #expect(Shortcuts.command(for: .character("8"), modifiers: .command, typing: true) == .show(.chat))
        #expect(Shortcuts.command(for: .down, modifiers: [], typing: true) == nil)
        #expect(Shortcuts.command(for: .escape, modifiers: [], typing: true) == .focusList)
        #expect(Shortcuts.command(for: .down, modifiers: [], typing: false) == .nextCard)
        #expect(Shortcuts.command(for: .up, modifiers: .command, typing: false) == .previousItem)
        #expect(Shortcuts.command(for: .up, modifiers: .command, typing: true) == nil)
        #expect(Shortcuts.command(for: .character("i"), modifiers: [.command, .option], typing: false) == nil)
        #expect(Shortcuts.command(for: .tab, modifiers: .shift, typing: false) == .previousPane)
    }

    @Test func everyCommandHasOneMenuItem() {
        let commands = Shortcuts.all.filter { !$0.alternate }.map(\.command)
        #expect(Set(commands).count == commands.count)
        // Ctrl+K is the one second key, for the search Cmd+K also opens.
        #expect(Shortcuts.all.filter(\.alternate).map(\.command) == [.search])
        #expect(Shortcuts.command(for: .character("k"), modifiers: .control, typing: true) == .search)
        #expect(!Shortcuts.inMenu(.character("k"), modifiers: .control) && Shortcuts.inMenu(.character("k"), modifiers: .command))
        #expect(commands.contains(.openInBrowser) && commands.contains(.focusList) && BoardView.allCases.allSatisfy { commands.contains(.show($0)) })
    }

    @Test func theSelectedRowStaysAfterItLeavesTheView() {
        func row(_ id: String) -> BoardLists.Row { .quest(.init(number: 1, title: id, cardID: id, enabled: true)) }
        let before = [BoardLists.Section(rows: [row("a"), row("b"), row("c")])]
        let after = [BoardLists.Section(rows: [row("new"), row("a"), row("c")])]
        let merged = LiveList.merge(previous: before, current: after, selected: .card("b"))
        #expect(merged[0].rows.compactMap(\.selection) == [.card("new"), .card("a"), .card("b"), .card("c")])
        #expect(LiveList.merge(previous: before, current: after, selected: .card("c")) == after)
    }

    @Test func detailFieldsOfAMultiDraftCard() throws {
        let board = try JSONDecoder().decode(BoardSnapshot.self, from: Fixtures.data("api/cards.json"))
        let card = try #require(board.cards.first { $0.id == "fx-github-multi" })
        let d = CardDetail(card, cardIDs: Set(board.cards.map(\.id)))
        #expect(d.meta.status == Chip("Needs you", .blue) && d.meta.project?.url != nil)
        #expect(d.drafts?.title == "Drafts (1 of 3 sent)" && d.drafts?.sendAll == 2)
        #expect(d.drafts?.items.map(\.chip) == [Chip("Sent", .green), Chip("Send failed", .red), Chip("Edited")])
        #expect(d.drafts?.items[1].error == "review thread not found")
        let email = try #require(board.cards.first { $0.id == "fx-email-new" })
        let e = CardDetail(email, cardIDs: [])
        #expect(e.drafts?.items[0].emailFields.map(\.label) == ["To", "Cc", "Bcc", "Subject"])
        #expect(e.conversation.map(\.text) == ["make the subject friendlier"] && !e.activity.contains { $0.text.first?.text.hasPrefix("Kade") == true })
    }
}

struct ChatUnreadTests {
    @Test func countsChloesRepliesAfterTheLastSeen() {
        let msgs = BoardSamples.chat([("1", "chloe"), ("2", "kade"), ("3", "chloe"), ("4", "chloe")])
        #expect(ChatUnread.count(msgs, lastSeen: nil) == 0)
        #expect(ChatUnread.count(msgs, lastSeen: "1") == 2)
        #expect(ChatUnread.count(msgs, lastSeen: "gone") == 3)
        #expect(ChatUnread.newestSeen(msgs) == "4" && ChatUnread.badge(12) == "9+")
    }
}

struct ChatHistoryTests {
    @Test func keepsOlderMessagesTheServerNoLongerServes() {
        let kept = BoardSamples.chat([("1", "kade"), ("2", "chloe"), ("3", "kade")])
        let served = BoardSamples.chat([("2", "chloe"), ("3", "kade"), ("4", "chloe")])
        #expect(ChatHistory.merge(kept, served).map(\.id) == ["1", "2", "3", "4"])
        #expect(ChatHistory.merge([], served).map(\.id) == ["2", "3", "4"])
        // A chat with nothing in common (another board) replaces what the app held.
        #expect(ChatHistory.merge(BoardSamples.chat([("9", "kade")]), served).map(\.id) == ["2", "3", "4"])
    }
}

struct ShortcutListTests {
    @Test func noDuplicateOrReservedKeys() {
        #expect(Shortcuts.problems().isEmpty, "\(Shortcuts.problems())")
    }

    @Test func theHelpSheetListsEveryMenuCommandOnce() {
        let listed = Shortcuts.help().flatMap { g in g.items.map(\.shortcut) }
        let menus = Shortcuts.all.filter { !$0.alternate }
        #expect(listed == menus.sorted { Shortcuts.menus.firstIndex(of: $0.menu)! < Shortcuts.menus.firstIndex(of: $1.menu)! })
        #expect(Shortcuts.help().flatMap(\.items).compactMap { $0.also?.keyText } == ["\u{2303}K"])
    }

    @Test func keysReadAsTheMenusDrawThem() {
        let text = Dictionary(Shortcuts.all.map { ($0.title, $0.keyText) }, uniquingKeysWith: { a, _ in a })
        #expect(text["Choice 1"] == "\u{2325}\u{2318}1")
        #expect(text["Send All"] == "\u{21E7}\u{2318}\u{21A9}")
        #expect(text["Leave Text Box or Back to List"] == "Esc")
        #expect(text["Keyboard Shortcuts"] == "\u{2318}/")
    }
}
