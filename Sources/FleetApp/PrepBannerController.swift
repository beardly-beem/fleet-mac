import FleetModel
import Foundation

/// Decides which prep banners show, from the board and what the user did with them, and saves that,
/// so a relaunch keeps snoozes and dismissals. A banner and its system notification go together:
/// acting on the banner clears the notification, and clicking the notification closes the banner.
@MainActor
final class PrepBannerController {
    private let file: StateFile<PrepBanners>
    private var state: PrepBanners
    private var meetings: [PrepMeeting] = []
    private let now: () -> Date
    private var wake: Task<Void, Never>?
    /// Meeting-prep alerts are on in Settings.
    var allowed: () -> Bool = { true }
    /// The banners to show now.
    var onShow: ([PrepMeeting]) -> Void = { _ in }
    var openCard: (String) -> Void = { _ in }
    /// Takes a meeting's notification out of Notification Center, by notice id.
    var clearNotice: (String) -> Void = { _ in }

    /// `now` is the clock, which the checks move by hand.
    init(file: StateFile<PrepBanners>, now: @escaping () -> Date = Date.init) {
        self.file = file
        self.now = now
        state = file.load() ?? PrepBanners()
    }

    /// A new board: its prep meetings, and the banners for those due.
    func update(_ board: BoardSnapshot) {
        meetings = allowed() ? MeetingAlerts.meetings(board: board, now: now()) : []
        if allowed() {
            state.keep(only: meetings)
            file.save(state)
        }
        refresh()
    }

    func act(_ action: PrepBannerAction, on meeting: PrepMeeting) {
        switch action {
        case .view:
            state.close(meeting)
            openCard(meeting.cardID)
        case .snooze(let minutes): state.snooze(meeting, minutes: minutes, now: now())
        case .dismiss: state.close(meeting)
        }
        clearNotice(meeting.notice.id)
        file.save(state)
        refresh()
    }

    /// A notification was clicked: a prep card's closes its due banners.
    func clicked(_ target: BoardTarget?) {
        guard case .card(let id) = target else { return }
        let due = meetings.filter { $0.cardID == id && $0.alertAt <= now() }
        guard !due.isEmpty else { return }
        due.forEach { state.close($0) }
        file.save(state)
        refresh()
    }

    /// Shows what is due now and wakes again when that next changes.
    func refresh() {
        onShow(state.showing(meetings, now: now()))
        wake?.cancel()
        guard let next = state.nextChange(meetings, now: now()) else { return }
        let wait = next.timeIntervalSince(now())
        wake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait + 0.5))
            if !Task.isCancelled { self?.refresh() }
        }
    }
}
