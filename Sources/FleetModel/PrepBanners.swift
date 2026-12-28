import Foundation

/// What the user does with a prep banner.
public enum PrepBannerAction: Hashable, Sendable {
    /// Opens the prep card. The banner goes.
    case view
    /// Hides it for this many minutes.
    case snooze(Int)
    case dismiss
}

/// The in-app banners for meetings whose prep alert is due, and what the user did with each. A banner
/// shows from the alert time (15 minutes before the start) until he views or dismisses it, or
/// until 15 minutes into the meeting. A snooze hides it for 5 or 10 minutes. Saved, so a relaunch
/// keeps them, and keyed by card and start, so a moved meeting is a new banner.
public struct PrepBanners: Codable, Equatable, Sendable {
    /// How long into the meeting a banner still shows.
    public static let grace: TimeInterval = 15 * 60

    /// Hidden until, by meeting key.
    private var snoozed: [String: Date] = [:]
    /// Viewed or dismissed, by meeting key.
    private var closed: Set<String> = []

    public init() {}

    /// The banners to show now, soonest meeting first. Several due at once all show, stacked.
    public func showing(_ meetings: [PrepMeeting], now: Date) -> [PrepMeeting] {
        meetings.filter { m in
            m.alertAt <= now && now < m.start.addingTimeInterval(Self.grace)
                && !closed.contains(m.key) && (snoozed[m.key].map { $0 <= now } ?? true)
        }
        .sorted { ($0.start, $0.cardID) < ($1.start, $1.cardID) }
    }

    public mutating func snooze(_ m: PrepMeeting, minutes: Int, now: Date) {
        snoozed[m.key] = now.addingTimeInterval(TimeInterval(minutes * 60))
    }

    /// Viewed, dismissed, or its notification clicked: gone for this meeting.
    public mutating func close(_ m: PrepMeeting) {
        closed.insert(m.key)
        snoozed[m.key] = nil
    }

    /// Forgets meetings no longer on the board, so the saved state stays small.
    public mutating func keep(only meetings: [PrepMeeting]) {
        let keys = Set(meetings.map(\.key))
        snoozed = snoozed.filter { keys.contains($0.key) }
        closed = closed.filter(keys.contains)
    }

    /// The next time what shows can change without a new board: an alert falling due, a snooze
    /// ending or a banner running out.
    public func nextChange(_ meetings: [PrepMeeting], now: Date) -> Date? {
        let times = meetings.flatMap { [$0.alertAt, $0.start.addingTimeInterval(Self.grace)] } + snoozed.values
        return times.filter { $0 > now }.min()
    }
}
