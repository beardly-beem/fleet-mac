import Foundation
import Testing
@testable import FleetModel

struct MeetingAlertsTests {
    /// 8:00 AM MST on Dec 8, 2026.
    let now = try! Date("2026-12-08T15:00:00Z", strategy: .iso8601)

    func board(_ cards: [String], when: [String: String] = [:]) throws -> BoardSnapshot {
        let items = when.map { #"{"card": "\#($0.key)", "title": "t", "when": "\#($0.value)"}"# }.joined(separator: ",")
        var json = String(decoding: try JSONEncoder().encode(BoardSamples.board(cards)), as: UTF8.self)
        json = String(json.dropLast()) + #", "attack": {"items": [\#(items)]}}"#
        return try JSONDecoder().decode(BoardSnapshot.self, from: Data(json.utf8))
    }

    func prep(_ id: String, start: String? = nil, status: String = "open") -> String {
        let field = start.map { #", "meeting_start": "\#($0)""# } ?? ""
        return BoardSamples.card(id, status: status, title: "Prep: Acme weekly standup",
                                 extra: #", "found": "**Who:** Pat, Sam, you.\n\n**Asks:** two"\#(field)"#)
    }

    @Test func fifteenMinutesBeforeTheMeetingStart() throws {
        let alerts = MeetingAlerts.upcoming(board: try board([prep("prep-2026-12-08-acme", start: "2026-12-08T17:30:00Z")]), now: now)
        #expect(alerts == [MeetingAlert(
            notice: Notice(id: "prep|prep-2026-12-08-acme", title: "In 15 min: Acme weekly standup",
                           body: "Card prep-2026-12-08-acme: Who: Pat, Sam, you.", target: .card("prep-2026-12-08-acme")),
            fireAt: try Date("2026-12-08T17:15:00Z", strategy: .iso8601))])
    }

    @Test func withoutAStartTheQuestLogTimeIsReadAsTodayInMountainTime() throws {
        let b = try board([prep("prep-2026-12-08-acme"), prep("prep-2026-12-08-noon"), prep("prep-2026-12-09-later")],
                          when: ["prep-2026-12-08-acme": "10:30 AM MT", "prep-2026-12-08-noon": "Noon MT", "prep-2026-12-09-later": "9 AM MT"])
        let alerts = MeetingAlerts.upcoming(board: b, now: now)
        #expect(alerts.map(\.notice.id) == ["prep|prep-2026-12-08-acme"])
        #expect(alerts.first?.fireAt == (try Date("2026-12-08T17:15:00Z", strategy: .iso8601)))
    }

    @Test func parsesTheQuestLogTimes() throws {
        let iso = { (s: String) in MeetingAlerts.time(s, on: now).map { $0.formatted(.iso8601) } }
        #expect(iso("10:30 AM MT") == "2026-12-08T17:30:00Z")
        #expect(iso("9 am") == "2026-12-08T16:00:00Z")
        #expect(iso("2:05 p.m. MST") == "2026-12-08T21:05:00Z")
        #expect(iso("12:15 PM MT") == "2026-12-08T19:15:00Z")
        #expect(iso("12 AM") == "2026-12-08T07:00:00Z")
        for bad in ["Noon MT", "Before 5 PM MT", "Today", "13:00 PM", "10:75 AM", ""] { #expect(iso(bad) == nil) }
    }

    @Test func pastClosedAndOtherCardsGetNone() throws {
        let b = try board([prep("prep-2026-12-08-past", start: "2026-12-08T15:10:00Z"),
                           prep("prep-2026-12-08-done", start: "2026-12-08T18:00:00Z", status: "done"),
                           BoardSamples.card("standup-2026-12-08", extra: #", "meeting_start": "2026-12-08T18:00:00Z""#)])
        #expect(MeetingAlerts.upcoming(board: b, now: now).isEmpty)
    }

    @Test func changesAddMovedAndCancelGone() throws {
        let a = MeetingAlert(notice: Notice(id: "prep|a", title: "", body: "", target: nil), fireAt: now)
        let b = MeetingAlert(notice: Notice(id: "prep|b", title: "", body: "", target: nil), fireAt: now)
        var movedB = b
        movedB.fireAt = now.addingTimeInterval(600)
        let c = MeetingAlert(notice: Notice(id: "prep|c", title: "", body: "", target: nil), fireAt: now)
        let (add, cancel) = MeetingAlerts.changes(from: [a, b], to: [movedB, c])
        #expect(add == [movedB, c] && cancel == ["prep|a"])
        let none = MeetingAlerts.changes(from: [a], to: [a])
        #expect(none.add.isEmpty && none.cancel.isEmpty)
    }
}
