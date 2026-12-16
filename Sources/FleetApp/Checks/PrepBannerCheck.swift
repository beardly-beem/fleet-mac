import AppKit
import FleetModel
import Foundation

/// The prep banner across the top of the window, on a clock the check moves: it shows at the
/// alert time, View opens the card, each snooze hides it for its minutes, Dismiss closes it, a
/// relaunch keeps all of that, a moved meeting is a new banner, a notification click closes it,
/// and two meetings due together show stacked. Acting on a banner clears its notification. On
/// screen, each banner pushes the whole board down by its height, so the list moves with it.
@MainActor
struct PrepBannerCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model, window = rig.native.window
        var cleared: [String] = []
        let notifier = Notifier(deliver: { _ in }, clear: { cleared += $0 })
        notifier.onOpen = { [native = rig.native] in native.open(AppLink($0)) }
        let file = StateFile<PrepBanners>(url: rig.sandbox.root.appending(path: "prep-banners.json"))
        let base = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 60).rounded(.down) * 60)
        var clock = base
        let prep = PrepBannerController(file: file, now: { clock })
        Wiring.connectPrep(prep, native: rig.native, store: rig.store, notifier: notifier)
        let today = MeetingAlerts.day(base)

        /// Moves the clock, then lets SwiftUI draw the change.
        func at(_ minutes: Double) async throws {
            clock = base.addingTimeInterval(minutes * 60)
            prep.refresh()
            try await settle()
        }
        func settle() async throws {
            for _ in 0..<5 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
        }
        func drop(_ slug: String, startsAt minutes: Double, name: String) async throws -> String {
            let id = "prep-\(today)-\(slug)"
            try rig.sandbox.dropCard(id: id, title: "Prep: \(name)", extra: [
                "found": "**Who:** Pat, Sam, you.\n\nMore below.",
                "meeting_start": base.addingTimeInterval(minutes * 60).formatted(.iso8601)])
            await rig.feed.refresh()
            try await waitUntil("\(id) fetched") { rig.store.board?.cards.contains { $0.id == id && $0.meetingStart != nil } == true
                && model.lists?.card(id) != nil }
            try await Task.sleep(for: .milliseconds(100))
            rig.render()
            return id
        }
        func shown() -> [String] { model.prepBanners.map(\.cardID) }
        // How far the banners push the list down from where it sits with none.
        rig.render()
        let baseline = try need(Self.listTop(in: window), "the board columns")
        func pushed() -> CGFloat { (Self.listTop(in: window) ?? baseline) - baseline }
        func meeting(_ id: String) -> PrepMeeting? { model.prepBanners.first { $0.cardID == id } }

        // MARK: Show and View

        let alpha = try await drop("alpha", startsAt: 20, name: "Alpha standup")
        let hiddenEarly = shown().isEmpty && abs(pushed()) < 1
        try await at(5)
        let one = pushed()
        try Snapshot.save(window, to: rig.sandbox.root.appending(path: "prep-banner.png"))
        let look = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "chloe-prep-banner.png")
        try? FileManager.default.removeItem(at: look)
        try? FileManager.default.copyItem(at: rig.sandbox.root.appending(path: "prep-banner.png"), to: look)
        report.expect(hiddenEarly && shown() == [alpha] && one > 30,
                      "the banner shows at the alert time, across the top",
                      "nothing at 20 minutes before, then at 15 minutes before \(shown()), which pushes the whole board down \(Int(one)) points")

        model.onPrepBanner(.view, try need(meeting(alpha), "the Alpha banner"))
        try await settle()
        report.expect(model.selection == .card(alpha) && shown().isEmpty && abs(pushed()) < 1 && cleared == ["prep|\(alpha)"],
                      "View opens the prep card and hides the banner", "list \(Int(pushed())) points from where it was, selection \(model.selection.map { "\($0)" } ?? "none"), banners \(shown()), cleared \(cleared)")

        // MARK: Snoozes and Dismiss

        let beta = try await drop("beta", startsAt: 20, name: "Beta review")
        var snoozes: [String] = []
        for (minutes, from) in [(5, 5.0), (10, 10.0)] {
            try await at(from)
            guard let m = meeting(beta) else { snoozes.append("\(minutes) min: no banner to snooze"); continue }
            model.onPrepBanner(.snooze(minutes), m)
            try await settle()
            let gone = shown().isEmpty && abs(pushed()) < 1
            try await at(from + Double(minutes) - 0.5)
            let still = shown().isEmpty
            try await at(from + Double(minutes))
            let back = shown() == [beta] && abs(pushed() - one) < 1
            snoozes.append("\(minutes) min: hidden \(gone && still), back after \(minutes) \(back)")
            if !(gone && still && back) { snoozes[snoozes.count - 1] += " WRONG" }
        }
        report.expect(snoozes.count == 2 && !snoozes.contains { $0.hasSuffix("WRONG") } && cleared.filter { $0 == "prep|\(beta)" }.count == 2,
                      "each snooze hides the banner for its minutes", snoozes.joined(separator: "; "))

        model.onPrepBanner(.dismiss, try need(meeting(beta), "the Beta banner"))
        try await at(21)
        report.expect(shown().isEmpty && abs(pushed()) < 1, "Dismiss hides it for that meeting", "nothing shows 1 minute into the meeting")

        // MARK: Relaunch

        let gamma = try await drop("gamma", startsAt: 30, name: "Gamma sync")
        try await at(15)
        model.onPrepBanner(.snooze(10), try need(meeting(gamma), "the Gamma banner"))
        var relaunched: [String] = []
        let again = PrepBannerController(file: file, now: { clock })
        again.onShow = { relaunched = $0.map(\.cardID) }
        again.update(try need(rig.store.board, "the board"))
        let afterRelaunch = relaunched
        clock = base.addingTimeInterval(25 * 60)
        again.refresh()
        report.expect(afterRelaunch.isEmpty && relaunched == [gamma],
                      "a relaunch keeps views, dismissals and snoozes",
                      "relaunched at the same minute: \(afterRelaunch) (alpha viewed, beta dismissed, gamma snoozed); 10 minutes on: \(relaunched)")
        try await at(25)

        // MARK: Moved meeting, notification click

        _ = try await drop("beta", startsAt: 35, name: "Beta review")
        report.expect(shown().contains(beta), "a moved meeting is a new alert", "Beta moved to 35 and shows again at 25: \(shown())")

        notifier.clicked(.card(beta))
        try await settle()
        report.expect(!shown().contains(beta) && model.selection == .card(beta), "a notification click opens the card and closes its banner",
                      "selection \(model.selection.map { "\($0)" } ?? "none"), banners \(shown())")
        model.onPrepBanner(.dismiss, try need(meeting(gamma), "the Gamma banner"))

        // MARK: Two at once

        let delta = try await drop("delta", startsAt: 38, name: "Delta kickoff")
        let epsilon = try await drop("epsilon", startsAt: 36, name: "Epsilon call")
        try await at(24)
        let two = pushed()
        try Snapshot.save(window, to: rig.sandbox.root.appending(path: "prep-banners-two.png"))
        let lookTwo = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "chloe-prep-banners-two.png")
        try? FileManager.default.removeItem(at: lookTwo)
        try? FileManager.default.copyItem(at: rig.sandbox.root.appending(path: "prep-banners-two.png"), to: lookTwo)
        report.expect(shown() == [epsilon, delta] && two > one + 40, "two meetings due together show stacked, soonest first",
                      "\(shown().map { $0.split(separator: "-").last ?? "" }), pushing the board down \(Int(two)) points against \(Int(one)) for one")
    }

    /// The top of the board's columns (the outermost split view), in window points from the
    /// top. Banners push it down.
    static func listTop(in window: NSWindow) -> CGFloat? {
        func splits(_ v: NSView) -> [NSSplitView] { ((v as? NSSplitView).map { [$0] } ?? []) + v.subviews.flatMap(splits) }
        guard let split = window.contentView.map(splits)?.first(where: { $0.window != nil }) else { return nil }
        return (window.contentView?.frame.height ?? 0) - split.convert(split.bounds, to: nil).maxY
    }
}
