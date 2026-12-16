import Foundation

/// Times the way the board page writes them.
public enum TimeText {
    /// Reads the server's ISO 8601 times, with or without fractional seconds, and bare dates.
    public static func date(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        if let d = try? Date(iso, strategy: .iso8601) { return d }
        if let d = try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return d }
        return try? Date(iso, strategy: Date.ISO8601FormatStyle().year().month().day())
    }

    /// "just now", "5m ago", "3h ago" or "2d ago". Empty for no time.
    public static func ago(_ iso: String?, now: Date) -> String {
        guard let date = date(iso) else { return "" }
        let s = now.timeIntervalSince(date)
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60))m ago" }
        if s < 86400 { return "\(Int(s / 3600))h ago" }
        return "\(Int(s / 86400))d ago"
    }

    /// "Mon, Dec 7, 3:04 PM MST".
    public static func when(_ iso: String?, zone: TimeZone = .current) -> String {
        guard let date = date(iso) else { return iso ?? "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.dateFormat = "EEE, MMM d 'at' h:mm a zzz"
        return f.string(from: date)
    }

    /// A note's time: "3:04 PM" for today, "Dec 7, 3:04 PM" for another day.
    public static func note(_ iso: String?, now: Date, zone: TimeZone = .current) -> String {
        guard let date = date(iso) else { return iso ?? "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "h:mm a" : "MMM d, h:mm a"
        return f.string(from: date)
    }

    /// "Dec 7".
    public static func shortDate(_ iso: String?, zone: TimeZone = .current) -> String {
        guard let date = date(iso) else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = zone
        f.dateFormat = "MMM d"
        return f.string(from: date)
    }

    /// Whole days since a time, never below zero.
    public static func daysSince(_ iso: String?, now: Date) -> Int? {
        date(iso).map { max(0, Int(now.timeIntervalSince($0) / 86400)) }
    }
}

/// A time the board shows relative to now, such as "Created 5m ago", with the full date for hover.
public struct RelativeTime: Sendable, Hashable {
    public var prefix: String
    public var iso: String

    public init(_ prefix: String, _ iso: String) {
        self.prefix = prefix
        self.iso = iso
    }

    public func text(now: Date) -> String { prefix + TimeText.ago(iso, now: now) }

    public func full(zone: TimeZone = .current) -> String { TimeText.when(iso, zone: zone) }
}
