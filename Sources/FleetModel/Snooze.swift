import Foundation

/// The snooze times the web board offers, with its math: Tomorrow 8am is 24 hours on, at 8am,
/// and Monday 8am is next Monday (a week on when today is Monday).
public enum Snooze {
    public struct Preset: Hashable, Sendable {
        public var title: String
        public var until: Date
    }

    /// The fifth choice, after the four presets.
    public static let pickTitle = "Pick a time"

    public static func presets(now: Date, calendar: Calendar = .current) -> [Preset] {
        let at8 = { (d: Date) in calendar.date(bySettingHour: 8, minute: 0, second: 0, of: d)! }
        let weekday = calendar.component(.weekday, from: now) - 1 // Sunday is 0, as in JavaScript
        let toMonday = (8 - weekday) % 7 == 0 ? 7 : (8 - weekday) % 7
        return [
            Preset(title: "1 hour", until: now.addingTimeInterval(3600)),
            Preset(title: "3 hours", until: now.addingTimeInterval(3 * 3600)),
            Preset(title: "Tomorrow 8am", until: at8(now.addingTimeInterval(86400))),
            Preset(title: "Monday 8am", until: calendar.date(byAdding: .day, value: toMonday, to: at8(now))!),
        ]
    }
}
