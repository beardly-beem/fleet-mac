import FleetModel
import UserNotifications

/// Posts board notices as macOS notifications and reports clicks on them.
///
/// It never asks for permission by itself: `askPermissionIfNeeded` runs only on a normal
/// launch. Headless checks swap `deliver` for a recorder, so they post nothing.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// Called when the user clicks a notification. Nil opens the board as it is.
    var onOpen: (BoardTarget?) -> Void = { _ in }
    private let deliver: (UNNotificationRequest) -> Void
    /// Cancels pending notifications by id, or every pending one for nil.
    private let cancel: ([String]?) -> Void
    /// Takes shown notifications out of Notification Center, by id.
    private let clear: ([String]) -> Void
    /// The sound each notice plays, from Settings.
    var sound: NoticeSound = .rise
    /// The name to request for a sound. Nil plays the Mac's own.
    private let chimeName: (NoticeSound) -> String?
    /// The meeting alerts waiting in the system. Nil until the first schedule, which clears any
    /// left from an earlier launch (the app's only pending notifications are meeting alerts).
    private var scheduled: [MeetingAlert]?

    /// Posts to and cancels in the system's notification center, with the chimes in ~/Library/Sounds.
    override convenience init() {
        self.init(deliver: { UNUserNotificationCenter.current().add($0) }, cancel: { ids in
            let center = UNUserNotificationCenter.current()
            if let ids { center.removePendingNotificationRequests(withIdentifiers: ids) } else { center.removeAllPendingNotificationRequests() }
        }, clear: { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: $0) },
        chimeName: ChimeLibrary.user.name(for:))
    }

    /// For the checks: a recorder in place of the system, which never cancels the app's real alerts
    /// and never copies a chime into the user's sounds.
    init(deliver: @escaping (UNNotificationRequest) -> Void, cancel: @escaping ([String]?) -> Void = { _ in },
         clear: @escaping ([String]) -> Void = { _ in }, chimeName: @escaping (NoticeSound) -> String? = { _ in nil }) {
        self.deliver = deliver
        self.cancel = cancel
        self.clear = clear
        self.chimeName = chimeName
    }

    /// Receives clicks, and shows notices while the app is in front.
    func attachToSystem() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Shows the system prompt the first time only. Later launches change nothing.
    func askPermissionIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    func post(_ notice: Notice) {
        deliver(logged(Self.request(for: notice, sound: sound, chime: chimeName(sound))))
    }

    /// Takes a shown notice out of Notification Center.
    func clearDelivered(_ id: String) {
        clear([id])
    }

    /// Brings the pending meeting alerts in line with `alerts`: new and moved ones are added, gone ones cancelled.
    func schedule(_ alerts: [MeetingAlert]) {
        if scheduled == nil { cancel(nil) }
        let (add, gone) = MeetingAlerts.changes(from: scheduled ?? [], to: alerts)
        if !gone.isEmpty { cancel(gone) }
        for alert in add { deliver(logged(Self.request(for: alert.notice, sound: sound, chime: chimeName(sound), at: alert.fireAt))) }
        scheduled = alerts
    }

    /// Writes the request's sound to the sound log, then hands it on.
    private func logged(_ request: UNNotificationRequest) -> UNNotificationRequest {
        SoundLog.shared.notice(request.identifier, sound: Self.soundName(request.content.sound, sound: sound))
        return request
    }

    /// How the sound log names a request's sound.
    static func soundName(_ value: UNNotificationSound?, sound: NoticeSound) -> String {
        guard value != nil else { return "none (the \(sound.rawValue) chime could not be found)" }
        return value == .default ? "macOS default (picked in Settings)" : "the \(sound.rawValue) chime"
    }

    /// The sound for a notice: the picked chime by its name in ~/Library/Sounds, or the Mac's own
    /// sound only when the user picked that. A chime that could not be found is no sound at all: the
    /// Mac's default tone in its place was a sound nobody chose.
    static func sound(_ sound: NoticeSound, chime: String?) -> UNNotificationSound? {
        if sound == .system { return .default }
        return chime.map { UNNotificationSound(named: UNNotificationSoundName($0)) }
    }

    /// `chime` is the picked chime's installed name. `at` nil shows the notice now.
    static func request(for notice: Notice, sound: NoticeSound, chime: String?, at: Date? = nil) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.sound = Self.sound(sound, chime: chime)
        if notice.target != nil { content.userInfo = ["link": AppLink(notice.target).url.absoluteString] }
        // The event key as the id: the system replaces a notice with the same id instead of repeating it.
        let trigger = at.map {
            UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: $0), repeats: false)
        }
        return UNNotificationRequest(identifier: notice.id, content: content, trigger: trigger)
    }

    nonisolated static func target(from userInfo: [AnyHashable: Any]) -> BoardTarget? {
        if let link = (userInfo["link"] as? String).flatMap(URL.init(string:)).flatMap(AppLink.init(url:)) { return link.target }
        // Notices posted before app links named the card or the chat directly.
        if let card = userInfo["card"] as? String { return .card(card) }
        return userInfo["chat"] as? Bool == true ? .chat : nil
    }

    /// A click on a notification: the app comes forward on its card or the chat.
    func clicked(_ target: BoardTarget?) {
        onOpen(target)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let target = Self.target(from: response.notification.request.content.userInfo)
        await MainActor.run { clicked(target) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
