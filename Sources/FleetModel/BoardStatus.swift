import Foundation

/// The top bar's words and the watcher banner, by the web board's rules.
public enum BoardStatus {
    /// "Morning, Kade.", "Afternoon, Kade." or "Evening, Kade."
    public static func greeting(hour: Int) -> String {
        "\(hour < 12 ? "Morning" : hour < 17 ? "Afternoon" : "Evening"), Kade."
    }

    /// The red banner when the watcher last ran over 15 minutes ago, or has never run.
    public static func banner(watcherLastRun: String?, now: Date) -> String? {
        guard let last = TimeText.date(watcherLastRun) else {
            return "The watcher has not reported a run yet. New items may not be arriving. Run bin/fleet logs to see why."
        }
        let minutes = now.timeIntervalSince(last) / 60
        guard minutes > BoardEvents.staleAfter / 60 else { return nil }
        return "The watcher last ran \(Int(minutes.rounded())) minutes ago. New Slack, email, calendar and GitHub items are not arriving. Run bin/fleet logs to see why."
    }

    /// The banner when records were left out because they could not be read: the first reason,
    /// how many more, and that the rest loaded.
    public static func skippedBanner(_ skipped: [String]) -> String? {
        guard let first = skipped.first else { return nil }
        let more = skipped.count > 1 ? " (and \(skipped.count - 1) more)" : ""
        return "\(first)\(more). The rest of the board loaded."
    }
}

/// The 7-day Claude plan usage ring.
public struct UsageRing: Equatable, Sendable {
    public enum Tone: Sendable, Equatable { case normal, warn, high }

    /// 0 to 100.
    public var percent: Double
    public var tone: Tone
    /// Over 6 hours old: the ring fades.
    public var stale: Bool
    public var tooltip: String

    public static let staleAfter: TimeInterval = 6 * 3600

    /// Nil when there is no 7-day figure: the web board hides the ring then.
    public init?(_ usage: ClaudeUsage?, now: Date, zone: TimeZone = .current) {
        guard let usage, let used = usage.sevenDay?.usedPercentage else { return nil }
        percent = min(100, max(0, used))
        tone = percent >= 90 ? .high : percent >= 70 ? .warn : .normal
        let at = TimeText.date(usage.at)
        stale = at.map { now.timeIntervalSince($0) > Self.staleAfter } ?? true
        var reset = ""
        if let resets = usage.sevenDay?.resetsAt {
            let date = Date(timeIntervalSince1970: resets)
            if date > now {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US")
                f.timeZone = zone
                f.dateFormat = "EEE h:mm a"
                reset = ", resets \(f.string(from: date))"
            } else {
                reset = ", reset since then"
            }
        }
        tooltip = "Claude plan usage\n7-day: \(Int(used.rounded()))% used\(reset)\nAs of \(TimeText.ago(usage.at, now: now))"
            + (stale ? " (stale, no Claude session since)" : "")
    }

    /// "72%".
    public var label: String { "\(Int(percent.rounded()))%" }
}

/// Whether the app can reach the board server. The app updates on change, so instead of an
/// "Updated" time it shows whether it is live.
public enum Connection: Equatable, Sendable {
    case connecting
    case live
    case unreachable
    /// The server answered, but with something the app cannot read: the reason, in words.
    case unreadable(String)

    public var text: String {
        switch self {
        case .connecting: "Connecting…"
        case .live: "Live"
        case .unreachable: "Board server unreachable"
        case .unreadable(let reason): reason
        }
    }

    /// Unreachable or unreadable: the status shows red.
    public var isProblem: Bool {
        switch self {
        case .unreachable, .unreadable: true
        case .connecting, .live: false
        }
    }
}

/// Chloe's chat replies Kade has not seen in the chat view: the Chat row's "N new from Chloe"
/// and the chat button's badge (9+ cap).
public enum ChatUnread {
    /// Counts Chloe's messages after the last one seen. With nothing seen yet, history counts as read.
    public static func count(_ messages: [ChatMessage], lastSeen: String?) -> Int {
        let chloe = messages.filter { $0.from == .known(.chloe) }
        guard let lastSeen else { return 0 }
        guard let i = chloe.firstIndex(where: { $0.id == lastSeen }) else { return chloe.count }
        return chloe.count - 1 - i
    }

    /// What to remember as seen: Chloe's newest message.
    public static func newestSeen(_ messages: [ChatMessage]) -> String? {
        messages.last { $0.from == .known(.chloe) }?.id
    }

    public static func badge(_ count: Int) -> String? {
        count == 0 ? nil : count > 9 ? "9+" : String(count)
    }
}
