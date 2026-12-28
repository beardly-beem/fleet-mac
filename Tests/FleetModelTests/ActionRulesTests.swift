import Foundation
import Testing
@testable import FleetModel

struct ActionRulesTests {
    private static func card(_ json: String) -> Card {
        try! JSONDecoder().decode(Card.self, from: Data(#"{"id": "c", "title": "t", "source": "other", "created": "2026-12-07T10:00:00Z", "status": "open", \#(json)}"#.utf8))
    }

    private static let email = card(#""draft": {"kind": "email_new", "to": ["a@example.com"], "cc": [], "subject": "Hi", "body": "Hello"}"#)
    private static let multi = card(#""drafts": [{"kind": "slack", "body": "one"}, {"kind": "slack", "body": "two", "status": "sent"}, {"kind": "slack", "body": "three"}]"#)

    @Test func savesAreWhatTheWebBoardPosts() {
        var e = DraftEdits()
        e.set(.email(.to), "a@example.com, b@example.org ,", on: Self.email)
        #expect(e.saves(on: Self.email) == [.draft(body: "Hello", email: .init(to: "a@example.com, b@example.org ,", cc: "", subject: "Hi"))])
        #expect(DraftSave.item(index: 2, body: "x", email: nil).body == ["index": .number(2), "body": .string("x")])
        e.set(.email(.bcc), "c@example.net", on: Self.email)
        #expect(e.saves(on: Self.email).first?.body["bcc"] == .string("c@example.net"))
        #expect(DraftSave.draft(body: "b", email: nil).body == ["body": .string("b")])
    }

    @Test func anEditEqualToTheServerIsNoEdit() {
        var e = DraftEdits()
        e.set(.body, "Hello there", on: Self.email)
        #expect(e.draftIsDirty && e.value(.body, on: Self.email) == "Hello there")
        e.set(.body, "Hello", on: Self.email)
        e.set(.email(.to), " a@example.com ,", on: Self.email)
        #expect(e.isEmpty, "addresses compare as the server splits them")
    }

    @Test func editsSurviveARefetchUntilTheServerHoldsThem() {
        var e = DraftEdits()
        e.set(.item(0), "one, edited", on: Self.multi)
        e.set(.item(2), "three, edited", on: Self.multi)
        #expect(e.pruned(on: Self.multi) == e)
        var saved = Self.multi
        saved.drafts![0].body = "one, edited"
        saved.drafts![2].status = .known(.sent)
        #expect(e.pruned(on: saved).isEmpty)
    }

    @Test func aSendSavesOnlyItsOwnEditsFirst() {
        var e = DraftEdits()
        e.set(.item(0), "a", on: Self.multi)
        e.set(.item(2), "b", on: Self.multi)
        #expect(e.saves(before: .item(2), on: Self.multi) == [.item(index: 2, body: "b", email: nil)])
        #expect(e.saves(before: .all, on: Self.multi) == [.item(index: 0, body: "a", email: nil), .item(index: 2, body: "b", email: nil)])
    }

    private static let slack = card(#""draft": {"kind": "slack", "body": "long body"}"#)

    @Test func aRewriteUnderAnEditWaitsForUsersPick() {
        var e = DraftEdits()
        e.set(.body, "long body, edited", on: Self.slack)
        #expect(!e.changedOnBoard(nil, on: Self.slack))
        var rewritten = Self.slack
        rewritten.draft!.body = "short"
        let held = e.pruned(on: rewritten)
        #expect(held.value(.body, on: rewritten) == "long body, edited", "the edit survives the rewrite")
        #expect(held.changedOnBoard(nil, on: rewritten) && held.changedOnBoard(before: .draft, on: rewritten) && held.changedOnBoard(before: .all, on: rewritten))
        var kept = held
        kept.set(.body, "long body, edited more", on: rewritten)
        #expect(kept.changedOnBoard(nil, on: rewritten), "typing on does not answer the question")
        kept.keepMine(nil, on: rewritten)
        #expect(!kept.changedOnBoard(nil, on: rewritten) && kept.saves(on: rewritten) == [.draft(body: "long body, edited more", email: nil)])
        var used = held
        used.useServed(nil)
        #expect(used.isEmpty && used.value(.body, on: rewritten) == "short")
    }

    @Test func aRewriteWithNoEditIsJustShown() {
        var rewritten = Self.slack
        rewritten.draft!.body = "short"
        #expect(DraftEdits().pruned(on: rewritten).isEmpty && DraftEdits().value(.body, on: rewritten) == "short")
    }

    @Test func editsToADraftThatIsGoneAreSetAsideAndNeverSaved() {
        var e = DraftEdits()
        e.set(.body, "long body, edited", on: Self.slack)
        let several = Self.card(#""drafts": [{"kind": "slack", "body": "short"}]"#)
        let aside = e.pruned(on: several)
        #expect(aside.setAside == "long body, edited" && aside.saves(on: several).isEmpty && !aside.changedOnBoard(before: .all, on: several))
        #expect(aside.pruned(on: several).setAside == "long body, edited", "it stays until the user discards it")
        var gone = aside
        gone.discardSetAside()
        #expect(gone.isEmpty)
        var items = DraftEdits()
        items.set(.item(0), "one, edited", on: Self.multi)
        #expect(items.pruned(on: Self.slack).setAside == "one, edited", "several drafts becoming one")
    }

    @Test func aNewItemLeavesEditsToTheOthersAlone() {
        var e = DraftEdits()
        e.set(.item(0), "one, edited", on: Self.multi)
        var grown = Self.multi
        grown.drafts!.append(grown.drafts![0])
        grown.drafts![3].body = "a thread reply"
        let held = e.pruned(on: grown)
        #expect(held == e && !held.changedOnBoard(before: .all, on: grown) && held.setAside == nil)
        var rewritten = grown
        rewritten.drafts![0].body = "one, rewritten"
        let changed = e.pruned(on: rewritten)
        #expect(changed.changedOnBoard(0, on: rewritten) && changed.changedOnBoard(before: .item(0), on: rewritten)
                && !changed.changedOnBoard(before: .item(2), on: rewritten) && changed.changedOnBoard(before: .all, on: rewritten))
    }

    private static let emails = card(#"""
        "drafts": [{"kind": "email_new", "to": ["one@example.com"], "cc": [], "subject": "One", "body": "b1"},
                   {"kind": "email_new", "to": ["two@example.com"], "cc": ["c2@example.com"], "bcc": ["h2@example.com"], "subject": "Two", "body": "b2"},
                   {"kind": "email_new", "to": ["three@example.com"], "cc": [], "subject": "Three", "body": "b3"}]
        """#)

    @Test func eachEmailItemHasItsOwnLines() {
        var e = DraftEdits()
        e.set(.itemEmail(1, .to), "new@example.com", on: Self.emails)
        e.set(.itemEmail(1, .bcc), "h2@example.com, h3@example.com", on: Self.emails)
        #expect(e.value(.itemEmail(0, .to), on: Self.emails) == "one@example.com")
        #expect(e.value(.itemEmail(2, .to), on: Self.emails) == "three@example.com")
        #expect(e.value(.itemEmail(0, .bcc), on: Self.emails) == "" && e.value(.itemEmail(2, .bcc), on: Self.emails) == "")
        #expect(e.itemIsDirty(1) && !e.itemIsDirty(0) && !e.itemIsDirty(2) && !e.draftIsDirty)
        let saves = e.saves(on: Self.emails)
        #expect(saves == [.item(index: 1, body: "b2", email: .init(to: "new@example.com", cc: "c2@example.com", bcc: "h2@example.com, h3@example.com", subject: "Two"))])
        #expect(saves.first?.body == ["index": .number(1), "body": .string("b2"), "to": .string("new@example.com"), "cc": .string("c2@example.com"),
                                      "bcc": .string("h2@example.com, h3@example.com"), "subject": .string("Two")])
        var saved = Self.emails
        saved.drafts![1].to = ["new@example.com"]
        saved.drafts![1].bcc = ["h2@example.com", "h3@example.com"]
        #expect(e.pruned(on: saved).isEmpty)
    }

    @Test func bccShowsOnReadOnlyDraftsOnlyWithAddresses() {
        let fields = { (c: Card) in CardDetail(c, cardIDs: []).drafts?.items.map { $0.emailFields.map(\.label) } }
        #expect(fields(Self.emails)?[0] == ["To", "Cc", "Bcc", "Subject"])
        var sent = Self.emails
        sent.drafts![0].status = .known(.sent)
        sent.drafts![1].status = .known(.sent)
        #expect(fields(sent)?[0] == ["To", "Cc", "Subject"] && fields(sent)?[1] == ["To", "Cc", "Bcc", "Subject"])
        #expect(CardDetail(Self.emails, cardIDs: []).drafts?.items[1].emailFields[0].field == .itemEmail(1, .to))
    }

    @Test func actionBodies() {
        #expect(CardAction.send(.item(1), saveFirst: []).body == ["index": .number(1)])
        #expect(CardAction.send(.all, saveFirst: []).body == ["all": .bool(true)])
        #expect(CardAction.choose("Retry").body == ["choice": .string("Retry")])
        let until = try! Date("2026-12-08T15:00:00Z", strategy: .iso8601)
        #expect(CardAction.snooze(until: until).body == ["until": .string("2026-12-08T15:00:00.000Z")])
        #expect(CardAction.reply(text: "hi", files: [FleetModel.Attachment(name: "a.txt", data: Data("x".utf8))]).body
                == ["text": .string("hi"), "files": .array([.object(["name": .string("a.txt"), "data": .string("eA==")])])])
    }

    @Test func aConfirmedSendShowsAtOnce() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/api/cards.json")
        let board = try JSONDecoder().decode(BoardSnapshot.self, from: Data(contentsOf: url))
        let sent = board.confirming(.send(.draft, saveFirst: []), on: "fx-slack-thread", result: .init(ok: true))
        #expect(sent?.cards.first { $0.id == "fx-slack-thread" }?.status == .known(.sent))
        let item = board.confirming(.send(.item(2), saveFirst: []), on: "fx-github-multi", result: .init(ok: true))
        let multi = item?.cards.first { $0.id == "fx-github-multi" }
        #expect(multi?.drafts?[2].status == .known(.sent) && multi?.status == .known(.open))
        #expect(board.confirming(.send(.draft, saveFirst: []), on: "fx-slack-thread", result: .init(ok: false, error: "x")) == nil)
        #expect(board.confirming(.done, on: "fx-slack-thread", result: .init(ok: true)) == nil)
    }

    @Test func oneRequestPerActionAtATime() {
        var f = InFlight()
        let first = f.begin(.init("c", .send))
        let repeated = f.begin(.init("c", .send))
        let other = f.begin(.init("c", .save)) && f.begin(.init("d", .send))
        #expect(first && !repeated && other)
        f.end(.init("c", .send))
        let again = f.begin(.init("c", .send))
        #expect(again)
    }

    @Test func outcomesReadAsTheBoardWritesThem() {
        #expect(ActionOutcome.done(.init(ok: false, error: "item 2: boom (stopped, later items not sent)")).message(for: .send)
                == "Send failed: item 2: boom (stopped, later items not sent)")
        #expect(ActionOutcome.done(.init(ok: true, delivered: false)).message(for: .reply) == Conversation.notDeliveredOnCard)
        #expect(ActionOutcome.done(.init(ok: true, delivered: true)).message(for: .reply) == nil)
    }

    /// The web board's snoozeTimes(), worked out by hand for a Saturday evening and a Monday.
    @Test func snoozeMathMatchesTheWebBoard() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Denver")!
        let saturday = try! Date("2026-12-05T20:30:00-07:00", strategy: .iso8601)
        let p = Snooze.presets(now: saturday, calendar: cal)
        #expect(p.map(\.title) == ["1 hour", "3 hours", "Tomorrow 8am", "Monday 8am"])
        #expect(p[0].until == saturday.addingTimeInterval(3600) && p[1].until == saturday.addingTimeInterval(10800))
        #expect(p[2].until == (try! Date("2026-12-06T08:00:00-07:00", strategy: .iso8601)))
        #expect(p[3].until == (try! Date("2026-12-07T08:00:00-07:00", strategy: .iso8601)))
        let monday = try! Date("2026-12-07T07:00:00-07:00", strategy: .iso8601)
        #expect(Snooze.presets(now: monday, calendar: cal)[3].until == (try! Date("2026-12-14T08:00:00-07:00", strategy: .iso8601)))
    }

    @Test func attachmentLimitsGiveTheWebBoardsMessages() {
        let small = FleetModel.Attachment(name: "a.png", data: Data([1]))
        var r = Attachments.add(Array(repeating: small, count: 7), to: [])
        #expect(r.list.count == 6 && r.message == "At most 6 files.")
        r = Attachments.add([FleetModel.Attachment(name: "big.pdf", data: Data(count: 10_000_001)), small], to: [])
        #expect(r.list == [small] && r.message == "big.pdf is over 10 MB.")
        r = Attachments.add([FleetModel.Attachment(name: "x.exe", data: Data([1]))], to: [])
        #expect(r.list.isEmpty && r.message == "x.exe: that file type is not allowed")
        let name = Attachments.pastedName(at: try! Date("2026-12-07T19:55:03Z", strategy: .iso8601))
        #expect(name == "pasted-2026-12-07-19-55-03.png")
    }

    @Test func waitingNotesAreFramedAsOnTheWebBoard() {
        let c = Conversation.waiting(WaitingKey(person: "Robin", what: "the SOW"))
        #expect(c.framed("Any news?") == "About the waiting item \"the SOW\" (waiting on Robin):\n\nAny news?")
        #expect(Conversation.card("x").framed("hi") == "hi")
    }

    /// Sends, choices, Done and Dismiss always need Cmd, so no single stray key can do them, and
    /// no action takes a key text editing uses.
    @Test func noStrayKeyActs() {
        let acting: (BoardCommand) -> Bool = {
            switch $0 {
            case .send, .sendAll, .choose, .done, .dismiss, .reopen, .snoozePick: true
            default: false
            }
        }
        let keys: [Key] = [.up, .down, .return, .escape, .tab] + "abcdefghijklmnopqrstuvwxyz0123456789.,;/".map { .character(String($0)) }
        for key in keys {
            for mods: KeyModifiers in [[], .shift] {
                for typing in [true, false] {
                    #expect(!(Shortcuts.command(for: key, modifiers: mods, typing: typing).map(acting) ?? false), "\(key) \(mods)")
                }
            }
        }
        let textKeys: [(String, KeyModifiers)] = [("a", .command), ("c", .command), ("v", .command), ("x", .command), ("z", .command), ("z", [.command, .shift])]
        for (k, m) in textKeys {
            #expect(!Shortcuts.all.contains { $0.key == .character(k) && $0.modifiers == m }, "\(k) is a text editing key")
        }
        #expect(Set(Shortcuts.all.map { "\($0.key)\($0.modifiers.rawValue)" }).count == Shortcuts.all.count, "every key is used once")
    }

    @Test func theSnoozePickerTakesOneToFive() {
        #expect(Shortcuts.command(for: .character("3"), modifiers: [], typing: false, snoozePicking: true) == .snoozePick(3))
        #expect(Shortcuts.command(for: .character("5"), modifiers: [], typing: false, snoozePicking: true) == .snoozePick(5))
        #expect(Shortcuts.command(for: .character("3"), modifiers: [], typing: false) == .show(.focus))
        #expect(Shortcuts.snoozePicks.map(\.title) == ["1 hour", "3 hours", "Tomorrow 8am", "Monday 8am", "Pick a time"])
    }
}
