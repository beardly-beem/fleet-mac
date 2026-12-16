import FleetAPI
import FleetModel
import Foundation
import Sandbox
import UserNotifications

/// Meeting-prep alerts against a sandbox server, with recorders in place of the system: a prep
/// card schedules its alert 15 minutes before `meeting_start`, a moved time moves it, a deleted
/// card cancels it, a time already past schedules nothing, and without `meeting_start` the Quest
/// log's `when` is read as today in Mountain time. A click opens the prep card.
@MainActor
struct MeetingAlertsCheck {
    @MainActor final class Recorder {
        var added: [UNNotificationRequest] = []
        var cancelled: [[String]?] = []
        func last(_ id: String) -> UNNotificationRequest? { added.last { $0.identifier == id } }
    }

    func run(into report: inout CheckReport) async throws {
        let sandbox = try await Task.detached { try Sandbox.start() }.value
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: .sandbox(sandbox))
        let file = StateFile<Attention.Saved>(url: sandbox.root.appending(path: "app-attention.json"))
        let rec = Recorder()
        let store = BoardStore(diff: Attention.savedDiff(file))
        let attention = Attention(store: store, notifier: Notifier(deliver: { rec.added.append($0) }, cancel: { rec.cancelled.append($0) }), file: file)
        let feed = BoardFeed(client: client, fleetRoot: sandbox.root)
        store.start(feed: feed)
        defer { store.stop() }
        defer { withExtendedLifetime(attention) {} }
        try await waitUntil("first fetch") { store.board != nil }
        report.expect(rec.cancelled.first == .some(nil), "a launch clears alerts left from the last one",
                      "first change to the system: \(rec.cancelled.first.map { "\($0.map { "\($0)" } ?? "cancel all")" } ?? "none")")

        let now = Date()
        let today = MeetingAlerts.day(now)
        let id = "prep-\(today)-check"
        func start(_ minutes: Double) -> Date { Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60 + minutes).rounded(.down) * 60) }
        func fires(_ request: UNNotificationRequest?) -> Date? { (request?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
        func drop(_ id: String, _ startAt: Date?) throws {
            var extra: [String: Any] = ["found": "**Who:** Pat, Sam, you.\n\nMore below."]
            if let startAt { extra["meeting_start"] = startAt.formatted(.iso8601) }
            try sandbox.dropCard(id: id, title: "Prep: Check standup", extra: extra)
        }

        try drop(id, start(40))
        try await waitUntil("the alert") { rec.last("prep|\(id)") != nil }
        let first = rec.last("prep|\(id)")
        let target = first.flatMap { Notifier.target(from: $0.content.userInfo) }
        report.expect(fires(first) == start(25) && target == .card(id) && first?.content.title == "In 15 min: Check standup"
                      && first?.content.body == "Card \(id): Who: Pat, Sam, you.",
                      "a prep card schedules its alert 15 minutes before the meeting",
                      "\"\(first?.content.title ?? "")\" / \"\(first?.content.body ?? "")\" at \(fires(first)?.formatted(.iso8601) ?? "no time") for a \(start(40).formatted(.iso8601)) start, opening \(target.map { "\($0)" } ?? "nothing")")

        let before = rec.added.count
        for _ in 0..<3 { await feed.refresh(); try await Task.sleep(for: .milliseconds(150)) }
        report.expect(rec.added.count == before, "an unchanged board schedules nothing again", "\(rec.added.count - before) requests after three more fetches")

        try drop(id, start(70))
        try await waitUntil("the moved alert") { fires(rec.last("prep|\(id)")) == start(55) }
        report.pass("a moved meeting moves its alert", "now at \(start(55).formatted(.iso8601)), same id, so the system replaces the old one")

        let pastID = "prep-\(today)-past"
        try drop(pastID, start(10))
        try await waitUntil("the past card fetched") { store.board?.cards.contains { $0.id == pastID } == true }
        try await Task.sleep(for: .milliseconds(200))
        report.expect(rec.last("prep|\(pastID)") == nil, "an alert time already past schedules nothing", "meeting in 10 minutes, no request")

        // The Quest log's time, read as today in Mountain time.
        let fallbackID = "prep-\(today)-fallback"
        let at = start(50)
        var denver = Calendar(identifier: .gregorian)
        denver.timeZone = TimeZone(identifier: "America/Denver")!
        let hm = denver.dateComponents([.hour, .minute], from: at)
        let when = String(format: "%d:%02d %@ MT", (hm.hour! + 11) % 12 + 1, hm.minute!, hm.hour! < 12 ? "AM" : "PM")
        if MeetingAlerts.day(at) != today {
            report.pass("the Quest log time stands in for a missing start", "skipped: 50 minutes from now is tomorrow in Mountain time")
        } else {
            try drop(fallbackID, nil)
            let attack = ["items": [["card": fallbackID, "title": "Check standup prep", "when": when]]]
            try JSONSerialization.data(withJSONObject: attack).write(to: sandbox.root.appending(path: "out/board/attack.json"))
            await feed.refresh()
            try await waitUntil("the fallback alert") { rec.last("prep|\(fallbackID)") != nil }
            report.expect(fires(rec.last("prep|\(fallbackID)")) == start(35), "the Quest log time stands in for a missing start",
                          "\"\(when)\" fires at \(fires(rec.last("prep|\(fallbackID)"))?.formatted(.iso8601) ?? "none")")
        }

        try sandbox.removeCard(id: id)
        try await waitUntil("the cancel") { rec.cancelled.contains { $0?.contains("prep|\(id)") == true } }
        report.pass("a deleted prep card cancels its alert", "cancelled prep|\(id)")
    }
}
