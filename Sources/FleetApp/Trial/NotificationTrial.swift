import UserNotifications

/// Notification permission and posting under the ad hoc signature.
enum NotificationTrial {
    static func run(mode: TrialMode) async -> TrialCheck {
        let center = UNUserNotificationCenter.current()
        let before = await center.notificationSettings().authorizationStatus
        switch mode {
        case .quiet:
            return TrialCheck(name: "notifications", result: .skipped,
                              detail: "permission is \(describe(before)), not asked in a quiet run")
        case .rebuild where before != .authorized:
            return TrialCheck(name: "notifications", result: .fail,
                              detail: "permission is \(describe(before)) after the rebuild, it was lost")
        case .first, .rebuild:
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                guard granted else {
                    return TrialCheck(name: "notifications", result: .fail, detail: "permission was not granted")
                }
                let content = UNMutableNotificationContent()
                content.title = "Chloe trial"
                content.body = mode == .first ? "Notifications work." : "Notifications still work after a rebuild."
                try await center.add(UNNotificationRequest(identifier: "trial-\(mode.rawValue)", content: content, trigger: nil))
                return TrialCheck(name: "notifications", result: .pass,
                                  detail: "permission was \(describe(before)) before asking, notification posted")
            } catch {
                return TrialCheck(name: "notifications", result: .fail, detail: "\(error)")
            }
        }
    }

    private static func describe(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "not asked yet"
        case .denied: "denied"
        case .authorized: "allowed"
        case .provisional: "provisional"
        case .ephemeral: "ephemeral"
        @unknown default: "unknown (\(status.rawValue))"
        }
    }
}
