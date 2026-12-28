import Foundation

/// A meeting-prep notification, due 15 minutes before the call.
public struct MeetingAlert: Equatable, Sendable {
    public var notice: Notice
    public var fireAt: Date
}

/// A meeting with an open prep card and a known start.
public struct PrepMeeting: Equatable, Sendable {
    public var cardID: String
    /// The meeting's name, from the card title without "Prep: ".
    public var name: String
    /// The first line of the card's found, who is on the call, plain.
    public var who: String?
    public var start: Date
    public var notice: Notice

    /// When the alert is due: the notification fires and the banner shows.
    public var alertAt: Date { start.addingTimeInterval(-MeetingAlerts.lead) }
    /// One alert per card and start, so a moved meeting is a new alert.
    public var key: String { "\(cardID)|\(start.formatted(.iso8601))" }
}

/// The meeting-prep notifications for the open prep cards (ids `prep-YYYY-MM-DD-<slug>`).
public enum MeetingAlerts {
    public static let lead: TimeInterval = 15 * 60
    /// Times in the Quest log are the user's, in Mountain time.
    static let zone = TimeZone(identifier: "America/Denver")!

    /// Every open prep card's meeting whose start is known: the card's `meeting_start`, or for
    /// today's prep cards the Quest log item's `when` read as today in Mountain time.
    public static func meetings(board: BoardSnapshot, now: Date) -> [PrepMeeting] {
        let when = Dictionary((board.attack?.items ?? []).compactMap { item in item.card.map { ($0, item.when) } },
                              uniquingKeysWith: { a, _ in a })
        return board.cards.compactMap { card -> PrepMeeting? in
            guard card.id.hasPrefix("prep-"), BoardEvents.isOpen(card),
                  let start = start(of: card, when: when[card.id] ?? nil, now: now) else { return nil }
            return PrepMeeting(cardID: card.id, name: name(card), who: who(card), start: start, notice: notice(card))
        }
    }

    /// Every alert still to come. A meeting whose alert time has passed gets none.
    public static func upcoming(board: BoardSnapshot, now: Date) -> [MeetingAlert] {
        meetings(board: board, now: now).filter { $0.alertAt > now }.map { MeetingAlert(notice: $0.notice, fireAt: $0.alertAt) }
    }

    static func start(of card: Card, when: String?, now: Date) -> Date? {
        if let iso = card.meetingStart { return try? Date(iso, strategy: .iso8601) }
        guard card.id.hasPrefix("prep-\(day(now))-"), let when else { return nil }
        return time(when, on: now)
    }

    /// "10:30 AM MT", "9 am" or "2:05 p.m. MDT" as that time on `day`'s date in Mountain time.
    /// Nil for anything else, such as "Noon MT" or "Before 5 PM MT".
    public static func time(_ text: String, on day: Date) -> Date? {
        let pattern = /^\s*(\d{1,2})(?::(\d{2}))?\s*([AaPp])\.?\s*[Mm]\.?(?:\s+M[SD]?T)?\s*$/
        guard let m = text.wholeMatch(of: pattern), let hour = Int(m.1), (1...12).contains(hour) else { return nil }
        let minute = m.2.flatMap { Int($0) } ?? 0
        guard minute < 60 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = hour % 12 + (m.3.lowercased() == "p" ? 12 : 0)
        parts.minute = minute
        return calendar.date(from: parts)
    }

    /// The date in Mountain time, as prep card ids carry it.
    public static func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    static func name(_ card: Card) -> String {
        card.title.hasPrefix("Prep: ") ? String(card.title.dropFirst(6)) : card.title
    }

    static func who(_ card: Card) -> String? {
        card.found?.split(whereSeparator: \.isNewline).first.map { String($0.replacing("**", with: "")) }
    }

    /// "In 15 min: <meeting>" over "Card <id>: <who is on the call>", opening the prep card.
    static func notice(_ card: Card) -> Notice {
        Notice(id: "prep|\(card.id)", title: NoticeRules.short("In 15 min: \(name(card))"),
               body: NoticeRules.short("Card \(card.id)\(who(card).map { ": " + $0 } ?? "")"), target: .card(card.id))
    }

    /// What to change in the system's pending alerts to go from `scheduled` to `wanted`: the
    /// alerts to add or move (a new one replaces a pending one with the same id) and the ids to cancel.
    public static func changes(from scheduled: [MeetingAlert], to wanted: [MeetingAlert]) -> (add: [MeetingAlert], cancel: [String]) {
        let ids = Set(wanted.map(\.notice.id))
        return (wanted.filter { !scheduled.contains($0) }, scheduled.map(\.notice.id).filter { !ids.contains($0) })
    }
}
