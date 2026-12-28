import os

/// Why a scrolling log moved when the user did not move it, in the system log, so a jump he reports
/// can be traced on his Mac without a debugger:
/// `log show --last 15m --predicate 'subsystem == "com.example.chloe" AND category == "scroll"'`.
/// Only the rare events are logged (a jump, a pin to the end, a new scroll view, a phase change),
/// never each frame, so it costs nothing while he scrolls.
enum ScrollLog {
    static let log = Logger(subsystem: "com.example.chloe", category: "scroll")
    /// A move bigger than this in one geometry change, with no scroll of the user's under way, is a jump.
    static let jump: Double = 40
}
